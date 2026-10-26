#[compute]
#version 450

// The shadows the clouds cast on the scene: every pixel's point in the world is followed up towards
// the sun through the cumulus and the stratus, the same noise the sky draws them from
// (filmic_procedural_sky.gdshaderinc), and darkened by what it passes through. Only the large
// shapes, which is all a shadow kilometres below shows of them.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source_depth;
layout(rgba16f, set = 0, binding = 1) uniform restrict image2D color_image;
layout(set = 0, binding = 2) uniform sampler2D cloud_noise;

layout(set = 0, binding = 3, std140) uniform Params {
	mat4 inv_projection;
	mat4 camera_transform;
	vec4 sun;          // xyz: direction towards the sun, w: how dark a full shadow is (0 - 1)
	vec4 amounts;      // x: cumulus, y: stratus, z: storminess, w: cumulus scale (km)
	vec4 layers;       // x: cumulus altitude, y: stratus altitude (km), z: softness, w: absorption
	vec4 wind;         // xy: direction, z: motion time, w: debug
} params;

// as in the sky shader
const float CLOUD_WIND_KM = 0.03;

float saturate(float value) { return clamp(value, 0.0, 1.0); }

float remap_saturate(float value, float low, float high) {
	return clamp((value - low) / max(high - low, 0.0001), 0.0, 1.0);
}

vec2 wind_offset_km(float speed) {
	return params.wind.xy * params.wind.z * CLOUD_WIND_KM * speed;
}

// cumulus_top() of the sky shader: the height (0 - 1 of the slab) the heap over the point reaches.
// A coarser mip drew the shadows as polygons: its texels, 300 m across, interpolated linearly.
float cumulus_top(vec2 p, float scale) {
	float storm = params.amounts.z;
	float billow = textureLod(cloud_noise, (p - wind_offset_km(1.0)) / scale, 1.5).r;
	float weather = textureLod(cloud_noise, (p - wind_offset_km(0.6)) / (scale * 6.7) + vec2(0.37, 0.11), 1.5).b;
	float coverage = saturate(params.amounts.x * mix(0.45, 1.5, weather) + storm * 0.15);
	float rise = remap_saturate(billow, 1.0 - coverage, 1.0 - coverage + mix(0.45, 0.25, storm));
	return 1.0 - (1.0 - rise) * (1.0 - rise);
}

float stratus_density(vec2 p) {
	float amount = params.amounts.y;
	vec2 uv = (p - wind_offset_km(0.8)) / (params.amounts.w * 2.3);
	float sheet = textureLod(cloud_noise, uv, 2.0).b;
	float lumps = textureLod(cloud_noise, uv * 4.0 + vec2(0.13, 0.71), 3.0).g;
	return remap_saturate(sheet * 0.8 + lumps * 0.2, 1.0 - amount * 1.3, 1.25 - amount * 1.05);
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(color_image);
	if (pixel.x >= size.x || pixel.y >= size.y) {
		return;
	}
	vec2 uv = (vec2(pixel) + 0.5) / vec2(size);
	float depth = textureLod(source_depth, uv, 0.0).r;
	// the sky (reverse Z: cleared to 0 at the far plane) casts no shadow on itself; anything else,
	// however far, is closer than that (a threshold cut the shadows off a few kilometres away)
	if (depth <= 0.0) {
		return;
	}
	vec4 view = params.inv_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
	vec3 world = (params.camera_transform * vec4(view.xyz / view.w, 1.0)).xyz;
	vec3 sun = params.sun.xyz;
	vec4 color = imageLoad(color_image, pixel);
	if (params.wind.w > 0.5) {
		// debug: the reconstructed world position, a grid of 10 m, blue 5 m off the ground
		color.rgb = vec3(fract(world.xz / 10.0), saturate(abs(world.y) / 5.0));
		imageStore(color_image, pixel, color);
		return;
	}
	if (sun.y <= 0.01) {
		return;
	}

	float storm = params.amounts.z;
	vec2 ground_km = world.xz / 1000.0;
	float above_km = world.y / 1000.0;
	vec2 towards_sun = sun.xz / sun.y;
	// thinner than the clouds themselves (12.5 per km), or every shadow is black to its very edge;
	// the softness widens the edge, as it does the clouds'
	float extinction = 3.0 * params.layers.w * 0.5;
	float edge = 0.25 + params.layers.z;
	float od = 0.0;

	if (params.amounts.x > 0.001 || storm > 0.001) {
		float base = params.layers.x;
		float thickness = 1.5 + storm * 4.5;
		float scale = params.amounts.w * (1.0 + storm * 0.8);
		// the run of the light through the slab, at four heights
		float run_km = thickness / sun.y * 0.25;
		for (int i = 0; i < 4; i++) {
			float height = (float(i) + 0.5) * 0.25;
			vec2 p = ground_km + towards_sun * (base + height * thickness - above_km);
			od += saturate((cumulus_top(p, scale) - height) / edge) * run_km;
		}
	}
	if (params.amounts.y > 0.001) {
		vec2 p = ground_km + towards_sun * (params.layers.y - above_km);
		// an overcast dims the light as a whole already (Skydome), this only takes its thicker parts
		od += stratus_density(p) * 0.12 / sun.y;
	}
	float shadow = 1.0 - exp(-od * extinction);
	color.rgb *= 1.0 - shadow * params.sun.w;
	imageStore(color_image, pixel, color);
}
