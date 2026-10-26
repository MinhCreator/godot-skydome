// The body of filmic_procedural_sky.gdshader and filmic_procedural_sky_half_res.gdshader, which
// differ only in drawing the clouds at half the resolution (CLOUDS_HALF_RES)

// R - cumulus billow, G - puffs, B - weather map / stratus, A - swirl / cirrus fibres
// (tools/bake_cloud_noise.gd)
uniform sampler2D cloud_noise : filter_linear_mipmap_anisotropic, repeat_enable;
// RGB - inverted Worley, coarse to fine: the puffs the cumulus are eroded into
// (tools/bake_cloud_detail_noise.gd)
uniform sampler3D cloud_detail_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2D moon_tex : source_color, filter_linear_mipmap, repeat_disable;

group_uniforms DaySky;
	uniform vec3 lower_sky_color : source_color = vec3(0.66, 0.71, 0.8);
	uniform vec3 horizon_color : source_color = vec3(0.82, 0.86, 0.89);
	uniform vec3 zenith_color : source_color = vec3(0.12, 0.24, 0.48);
	uniform float sky_energy : hint_range(0.0, 10.0) = 1.0;
	uniform float horizon_height : hint_range(-0.4, 0.5) = 0.05;
	uniform float horizon_softness : hint_range(0.02, 1.0) = 0.24;
	uniform float zenith_curve : hint_range(0.1, 8.0) = 1.65;
	uniform float horizon_glow_strength : hint_range(0.0, 4.0) = 0.5;

group_uniforms Atmosphere;
	uniform float atmosphere_horizon_level : hint_range(-0.2, 0.2) = -0.035;
	uniform float atmosphere_height : hint_range(0.02, 0.6) = 0.24;
	uniform float atmosphere_density : hint_range(0.0, 2.0) = 0.46;
	uniform float atmosphere_sun_scatter : hint_range(0.0, 2.0) = 0.34;
	uniform float atmosphere_sunset_boost : hint_range(0.0, 3.0) = 1.35;
	// sine of the sun elevation the sunset colours start to fade at / are gone above (Skydome.gd)
	// sine of the sun elevation the day values are reached in full at (Skydome.gd)
	uniform float day_full_altitude = 0.1045;
	uniform float sunset_fade_start = 0.0698;
	uniform float sunset_fade_end = 0.1736;

group_uniforms Rainbow;
	uniform float rainbow_intensity : hint_range(0.0, 2.0) = 0.0;
	uniform float rainbow_secondary_intensity : hint_range(0.0, 2.0) = 0.35;

group_uniforms Sunset;
	uniform vec3 sunset_bottom_color : source_color = vec3(1.0, 0.5, 0.2);
	uniform vec3 sunset_horizon_color : source_color = vec3(0.8, 0.2, 0.05);
	uniform vec3 sunset_zenith_color : source_color = vec3(0.4, 0.3, 0.5);
	uniform vec3 sunset_cloud_color : source_color = vec3(1.0, 0.4, 0.15);
	uniform vec3 sunset_sun_color : source_color = vec3(1.0, 0.4, 0.1);

group_uniforms NightSky;
	uniform vec3 night_lower_sky_color : source_color = vec3(0.03, 0.05, 0.09);
	uniform vec3 night_horizon_color : source_color = vec3(0.06, 0.1, 0.18);
	uniform vec3 night_zenith_color : source_color = vec3(0.01, 0.015, 0.03);
	uniform float night_sky_energy : hint_range(0.0, 10.0) = 1.0;
	uniform vec3 stars_color : source_color = vec3(1.0, 1.0, 1.0);
	uniform float stars_energy : hint_range(0.0, 50.0) = 2.0;
	uniform float stars_size_min : hint_range(0.005, 0.25) = 0.05;
	uniform float stars_size_max : hint_range(0.005, 0.4) = 0.14;
	uniform float stars_edge_softness : hint_range(0.25, 4.0) = 1.5;

group_uniforms GI;
	uniform vec3 gi_tint : source_color = vec3(1.0, 1.0, 1.0);
	uniform float gi_energy_multiplier : hint_range(0.0, 10.0) = 1.0;

group_uniforms Sun;
	uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.8);
	uniform float sun_disk_size : hint_range(0.0, 2.0) = 1.0;
	uniform float sun_disk_softness : hint_range(0.0, 1.0) = 0.5;
	uniform float sun_disk_strength : hint_range(0.0, 20.0) = 5.0;
	uniform float sun_seasonal_size_variation : hint_range(0.0, 10.0) = 1.0;
	uniform float sun_halo_size : hint_range(0.0, 2.0) = 1.0;
	uniform float sun_halo_strength : hint_range(0.0, 10.0) = 1.5;
	uniform float sun_atmosphere_size : hint_range(0.0, 4.0) = 1.0;
	uniform float sun_atmosphere_strength : hint_range(0.0, 10.0) = 1.0;
	uniform float sun_energy_scale : hint_range(0.0, 10.0) = 1.0;

group_uniforms Moon;
	uniform vec3 moon_color : source_color = vec3(0.9, 0.95, 1.0);
	uniform float moon_size : hint_range(0.0, 2.0) = 1.0;
	uniform float moon_glow_strength : hint_range(0.0, 10.0) = 1.0;
	uniform float moon_eclipse_size : hint_range(0.0, 4.0) = 2.5;
	uniform float moon_glow_size : hint_range(0.1, 4.0) = 1.0;
	// Moonlight through a thin cloud: a soft corona on the clouds around the moon
	uniform float moon_corona_strength : hint_range(0.0, 2.0) = 0.2;

uniform bool high_quality_sky = true;

group_uniforms HorizonFog;
	// Set by Skydome (fog_sky_horizon_curve): the fog's colour as Godot fogs the sky with it, the
	// share Godot lays over the whole sky and the density the terrain at the fog's end takes
	uniform vec3 horizon_fog_color = vec3(0.0);
	uniform float horizon_fog_curve = 0.0;
	uniform float horizon_fog_sky_affect = 0.0;
	uniform float horizon_fog_density = 0.0;
group_uniforms;

group_uniforms Clouds;
	// How much of each kind of cloud there is (Skydome.gd works it out of the coverage)
	uniform float cloud_cumulus : hint_range(0.0, 1.0) = 0.3;
	uniform float cloud_stratus : hint_range(0.0, 1.0) = 0.0;
	uniform float cloud_cirrus : hint_range(0.0, 1.0) = 0.2;
	// Towering, dark-based clouds before and in a storm
	uniform float cloud_storminess : hint_range(0.0, 1.0) = 0.0;
	// Lightning lighting the clouds up from inside
	uniform float cloud_flash : hint_range(0.0, 1.0) = 0.0;
	// Layer altitudes above the observer and the size of one noise tile, in kilometres
	uniform float cloud_cumulus_altitude = 1.5;
	uniform float cloud_stratus_altitude = 0.9;
	uniform float cloud_cirrus_altitude = 8.0;
	uniform float cloud_cumulus_scale = 9.0;
	uniform float cloud_cirrus_scale = 30.0;
	// Puffs per cumulus noise tile, and how far they roll out of a cloud as it billows
	uniform float cloud_detail_scale = 3.0;
	uniform float cloud_billow_strength : hint_range(0.0, 2.0) = 0.4;
	// Light a cloud swallows on its way through it: higher - darker cores and bases
	uniform float cloud_absorption : hint_range(0.0, 8.0) = 1.6;
	// Distance clouds fade into the horizon haze over, in kilometres
	uniform float cloud_visibility = 80.0;
	uniform float cloud_softness : hint_range(0.01, 1.0) = 0.12;
	uniform float cloud_opacity : hint_range(0.0, 1.0) = 0.85;
	uniform vec3 cloud_light_color : source_color = vec3(1.0, 0.98, 0.95);
	uniform vec3 cloud_shadow_color : source_color = vec3(0.4, 0.45, 0.55);
	uniform vec3 cloud_storm_color : source_color = vec3(0.3, 0.34, 0.37);
	uniform float cloud_forward_scatter : hint_range(0.0, 4.0) = 1.5;
	uniform float cloud_backscatter : hint_range(0.0, 1.0) = 0.2;
	uniform float sun_cloud_occlusion : hint_range(0.0, 1.0) = 0.8;

uniform vec3 custom_sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 custom_moon_dir = vec3(0.0, -1.0, 0.0);
uniform mat3 celestial_matrix = mat3(1.0);
uniform float rendered_day_of_year = 180.0;
uniform float rendered_time_of_day = 12.0;
uniform float observer_latitude_deg = 21.0;
uniform float cloud_time = 0.0;
// the direction the clouds drift in, and how far they have drifted (Skydome.gd sums it up)
uniform vec2 cloud_wind_direction = vec2(0.8, 0.3);
uniform vec2 cloud_wind_offset = vec2(0.0);
// how far they have drifted along their way, however it turned
uniform float cloud_wind_travel = 0.0;
uniform float cloud_evolution_time = 0.0;
// The camera's place in the world, so the clouds stay over the ground instead of following it (and
// the shadows they cast on it line up with them)
uniform vec2 cloud_origin_km = vec2(0.0);
// Quality: the most steps through the cumulus, and whether its puffs shade each other
uniform int cloud_max_steps = 128;
uniform bool cloud_detailed_lighting = true;
// Off - the cumulus are a flat layer, far cheaper
uniform bool cloud_volumetric = true;

const float ASTRONOMICAL_UNIT_KM = 149597870.7;
const float SOLAR_RADIUS_KM = 695700.0;
const float EARTH_EQUATORIAL_RADIUS_KM = 6378.137;
const float EARTH_POLAR_RADIUS_KM = 6356.752314245;
const float EARTH_ORBITAL_ECCENTRICITY = 0.0167086;
const float EARTH_SIDEREAL_YEAR_DAYS = 365.256363004;
const float EARTH_PERIHELION_DAY = 3.0;

float saturate(float value) { return clamp(value, 0.0, 1.0); }

float hash(vec3 p) {
	p = fract(p * vec3(123.34, 456.21, 876.45));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float get_observer_radius_km(float latitude_rad) {
	float cos_lat = cos(latitude_rad);
	float sin_lat = sin(latitude_rad);
	float equatorial_num = EARTH_EQUATORIAL_RADIUS_KM * EARTH_EQUATORIAL_RADIUS_KM * cos_lat;
	float polar_num = EARTH_POLAR_RADIUS_KM * EARTH_POLAR_RADIUS_KM * sin_lat;
	float equatorial_den = EARTH_EQUATORIAL_RADIUS_KM * cos_lat;
	float polar_den = EARTH_POLAR_RADIUS_KM * sin_lat;
	return sqrt(
		(equatorial_num * equatorial_num + polar_num * polar_num) /
		(equatorial_den * equatorial_den + polar_den * polar_den)
	);
}

float get_solar_disk_scale(float sun_alt) {
	float day_current = rendered_day_of_year + rendered_time_of_day / 24.0;
	float mean_anomaly = TAU * mod((day_current - EARTH_PERIHELION_DAY) / EARTH_SIDEREAL_YEAR_DAYS, 1.0);

	// Seasonal size variation (Physics = 0.0167 amplitude). We scale the amplitude aggressively with the parameter.
	// When variation is 1.0, it behaves like physics (~3.3% change).
	// When it is 10.0, the amplitude becomes 0.167 (meaning sun is ~33% larger in winter!)
	float dist_factor = 1.0 + (EARTH_ORBITAL_ECCENTRICITY * sun_seasonal_size_variation) * cos(mean_anomaly);

	// Cinematic "Moon Illusion" magnification.
	// Real sun doesn't grow, but perceived size increases at horizon.
	// We use a smooth curve that doesn't feel like a "squeezed ellipsoid" transition.
	float sun_alt_clamped = saturate(sun_alt);
	float atmospheric_magnification = 0.45; // Max 45% larger
	float magnification_curve = pow(1.0 - sun_alt_clamped, 2.5);
	float atmospheric_scale = 1.0 + atmospheric_magnification * magnification_curve;

	return dist_factor * atmospheric_scale;
}

// FAST RAINBOW APPROXIMATION
vec3 get_fast_rainbow_color(float angle_deg, float center_deg, float width_deg) {
	float t = (angle_deg - center_deg) / width_deg;
	if (abs(t) > 1.0) return vec3(0.0);
	
	// Spectral color approximation
	vec3 c = clamp(vec3(
		smoothstep(0.0, 0.4, t) * (1.0 - smoothstep(0.7, 1.0, t)), // Red/Orange
		smoothstep(0.3, 0.6, t) * (1.0 - smoothstep(0.8, 0.9, t)), // Green
		smoothstep(0.6, 0.9, t)                                   // Blue/Violet
	), 0.0, 1.0);
	
	// Shape of the lobe
	float envelope = exp(-4.0 * t * t);
	return c * envelope;
}

// CLOUDS
// Three layers on shells around the curved Earth, far to near: cirrus, cumulus, stratus. Each is
// shaded through its own thickness towards the light, so a cloud has bright tops and edges and a
// darker base instead of one flat colour.

const float CLOUD_EARTH_RADIUS_KM = 6371.0;
// Kilometres the clouds drift per unit of cloud_wind_offset (clouds_wind_strength, the wind at the
// ground in m/s, times clouds_motion_scale 0.12 a second): up where they are the wind blows half as
// strong again, so a metre a second at the ground drifts them at 1.5
const float CLOUD_WIND_KM = 0.0125;
// Billow cycles per unit of cloud_evolution_time, and how far (in puffs) one cycle rolls them
const float CLOUD_BILLOW_RATE = 0.25;
const float CLOUD_BILLOW_TRAVEL = 0.12;

struct CloudLight {
	vec3 dir;
	vec3 color;
	vec3 ambient;
	vec3 haze;
};

// Distance along dir to a layer altitude_km above the observer: short overhead, long and
// foreshortened towards the horizon
float cloud_layer_distance(vec3 dir, float altitude_km) {
	float b = CLOUD_EARTH_RADIUS_KM * max(dir.y, -0.02);
	return -b + sqrt(b * b + altitude_km * (2.0 * CLOUD_EARTH_RADIUS_KM + altitude_km));
}

float remap_saturate(float value, float low, float high) {
	return clamp((value - low) / max(high - low, 0.0001), 0.0, 1.0);
}

vec2 cloud_wind_offset_km(float speed) {
	return cloud_wind_offset * CLOUD_WIND_KM * speed - cloud_origin_km;
}

// The sun lights the clouds until it is a little below the horizon (a high cloud, raised by
// sun_alt_offset, a little longer), the moon after that; the ambient is the sky around them
CloudLight get_cloud_light(float day_blend, float sunset_blend, float sun_alt_offset) {
	CloudLight light;
	float sun_up = smoothstep(-0.06, 0.04, custom_sun_dir.y + sun_alt_offset);
	float moon_up = smoothstep(-0.05, 0.1, custom_moon_dir.y) * (1.0 - smoothstep(-0.18, -0.1, custom_sun_dir.y));
	float moon_illumination = smoothstep(-0.5, 0.5, dot(custom_sun_dir, -custom_moon_dir));
	bool by_sun = custom_sun_dir.y > -0.1;
	light.dir = by_sun ? custom_sun_dir : custom_moon_dir;
	vec3 sun_light = mix(sun_color, sunset_cloud_color, sunset_blend) * sun_energy_scale * sun_up;
	vec3 moon_light = moon_color * 0.22 * moon_illumination * moon_up;
	light.color = (by_sun ? sun_light : moon_light) * cloud_light_color;

	vec3 zenith = mix(night_zenith_color * night_sky_energy, mix(zenith_color, sunset_zenith_color, sunset_blend) * sky_energy, day_blend);
	vec3 horizon = mix(night_horizon_color * night_sky_energy, mix(horizon_color, sunset_horizon_color, sunset_blend) * sky_energy, day_blend);
	// with the sun low the shadows take the cool zenith, the light the warm horizon
	vec3 sky_light = mix(horizon, zenith, 0.5 + 0.3 * sunset_blend);
	float sky_luminance = dot(sky_light, vec3(0.2126, 0.7152, 0.0722));
	light.ambient = mix(sky_light, cloud_shadow_color * sky_luminance * 2.0, 0.35);
	light.haze = horizon;
	return light;
}

// A layer fades into the horizon haze with its distance
vec4 cloud_aerial(vec4 layer, float dist, vec3 haze) {
	float fog = 1.0 - exp(-dist / max(cloud_visibility, 1.0));
	layer.rgb = mix(layer.rgb, haze, fog);
	layer.a *= 1.0 - fog * 0.8;
	return layer;
}

// front (straight alpha) over back (premultiplied)
vec4 cloud_over(vec4 back, vec4 front) {
	return vec4(front.rgb * front.a + back.rgb * (1.0 - front.a), front.a + back.a * (1.0 - front.a));
}

// The cumulus body before its puffs: the billow over the coverage threshold
float cumulus_body(float billow, float coverage) {
	return remap_saturate(billow, 1.0 - coverage, 1.0 - coverage * 0.35);
}

vec3 cloud_flash_light(float density, float weather) {
	return vec3(0.75, 0.82, 1.0) * cloud_flash * 1.5 * (1.0 - exp(-density * 2.0)) * mix(0.3, 1.0, weather);
}

// Cumulus, and the cumulonimbus of a storm, as a volume: a slab above cloud_cumulus_altitude the
// heaps rise out of, each as tall as the billow under it is strong - flat bases, domed tops eroded
// into puffs, their sides showing towards the horizon and the light running through them
// steps through the slab: enough for one in its skin, a tenth of it deep
// How far (of the slab's height) the puffs swell a cloud out and pull it in
const float CUMULUS_PUFF_HEIGHT = 0.4;
// the coarsest puffs come four to a detail tile; this many tiles to one of cloud_detail_scale
const float CUMULUS_DETAIL_CELLS = 2.5;
const float CUMULUS_EXTINCTION = 12.5;
const int CUMULUS_MIN_STEPS = 24;
const int CUMULUS_MAX_STEPS = 128;

struct CumulusSample {
	float density;
	float puffs;
	// not even near a heap: the ray can take a longer step
	bool outside;
};

// The height above the observer of a point dist along dir, over the curved Earth
float cloud_point_height(vec3 dir, float dist) {
	return sqrt(dist * dist + CLOUD_EARTH_RADIUS_KM * CLOUD_EARTH_RADIUS_KM
		+ 2.0 * CLOUD_EARTH_RADIUS_KM * dist * dir.y) - CLOUD_EARTH_RADIUS_KM;
}

// How far up the slab (0 - 1) the heap over uv reaches, 0 where there is none: the billow over
// the coverage threshold, rounded into a dome - steep sides from a flat base, a broad crown
float cumulus_top(vec2 uv, vec2 weather_uv, float lod, out vec4 noise) {
	// the shape from a blurred billow, the sharp Worley ridges in it made tall spikes
	noise = textureLod(cloud_noise, uv, max(lod, 2.0));
	float weather = textureLod(cloud_noise, weather_uv, max(lod - 2.7, 0.0)).b;
	float coverage = saturate(cloud_cumulus * mix(0.45, 1.5, weather) + cloud_storminess * 0.15);
	float rise = remap_saturate(noise.r, 1.0 - coverage, 1.0 - coverage + mix(0.45, 0.25, cloud_storminess));
	// a dome: rising steeply from the rim, broad and round on top
	return 1.0 - (1.0 - rise) * (1.0 - rise);
}

// p - the point in kilometres, its y above the base; height - 0 at the base, 1 at the top of the slab
CumulusSample cumulus_density(vec3 p, vec2 uv, vec2 weather_uv, float height, float lod, float footprint, float erosion) {
	CumulusSample s;
	s.density = 0.0;
	s.puffs = 0.0;
	s.outside = true;
	vec4 noise;
	float top = cumulus_top(uv, weather_uv, lod, noise);
	// the puffs below raise it by up to half this much
	if (top <= 0.0 || top + CUMULUS_PUFF_HEIGHT * 0.5 <= height) {
		return s;
	}
	s.outside = false;
	// The puffs, in 3D: they rise through the cloud as it billows
	float detail_km = cloud_cumulus_scale / max(cloud_detail_scale, 0.1) / CUMULUS_DETAIL_CELLS;
	vec3 detail_p = (p - vec3(0.0, cloud_evolution_time * CLOUD_BILLOW_RATE * detail_km * 0.15, 0.0)) / detail_km
		+ vec3(noise.a * 0.3, 0.0, 0.0);
	float detail_lod = log2(max(footprint / detail_km * 64.0, 1.0));
	vec3 detail = textureLod(cloud_detail_noise, detail_p, detail_lod).rgb;
	s.puffs = dot(detail, vec3(0.625, 0.25, 0.125));
	// They swell the surface out and pull it in, the less near the flat base. Under it the density
	// builds up over a tenth of the slab, the finer puffs eating into it.
	float surface = top + (s.puffs - 0.5) * CUMULUS_PUFF_HEIGHT * smoothstep(0.0, 0.3, height) * smoothstep(0.0, 0.15, top);
	// The base is flat only roughly: it curls up towards the rim, sags under the puffs and fades
	// in over a stretch, not cut off along the bottom of the slab
	float bottom = 0.05 + 0.25 * (1.0 - top) * (1.0 - top) + (0.6 - s.puffs) * 0.12;
	// cloud_softness widens the fading edge only: the core stays as dense, so a softer cloud is no
	// more see-through inside (which let the rays run through all of it, 2.5x the cost at 0.55)
	float edge = clamp(cloud_softness * 0.8, 0.03, 0.5);
	float shape = saturate((surface - height) / edge) * smoothstep(bottom, bottom + 0.12, height);
	float erode = (1.0 - mix(detail.g, detail.b, height)) * erosion * mix(0.4, 0.8, height);
	s.density = remap_saturate(shape, erode, 1.0);
	return s;
}

// Henyey-Greenstein phase function, normalised to 1 at g = 0
float cloud_phase(float cos_theta, float g) {
	float g2 = g * g;
	return (1.0 - g2) / pow(1.0 + g2 - 2.0 * g * cos_theta, 1.5);
}

vec4 cumulus_layer(vec3 dir, CloudLight light, out float dist) {
	float storm = cloud_storminess;
	float base = cloud_cumulus_altitude;
	// a cumulonimbus towers
	float thickness = 1.5 + storm * 4.5;
	// not larger in a storm: scaling the noise slid every cloud, far ones by kilometres, as a storm
	// came on; they grow where they are instead
	float scale = cloud_cumulus_scale;
	float start = cloud_layer_distance(dir, base);
	// towards the horizon the ray runs through the slab for a hundred kilometres, the far end of it
	// lost in the haze (and the further it went the more clouds it lit, 2.5x the cost at 80 km)
	float end = min(cloud_layer_distance(dir, base + thickness), start + 30.0);
	dist = start;
	if (dir.y < -0.02) {
		return vec4(0.0);
	}
	// the angle one pixel spans, for the mip level of the noise at a distance
	float pixel_angle = max(length(fwidth(dir)), 1e-5);
	// and how much the slab foreshortens it towards the horizon
	float grazing = inversesqrt(max(dir.y, 0.03));
	vec2 wind = cloud_wind_offset_km(1.0);
	vec2 weather_wind = cloud_wind_offset_km(0.6);
	float erosion = mix(0.7, 0.4, storm);
	// how fast a cloud stops the light, per kilometre
	float extinction = CUMULUS_EXTINCTION;
	float light_extinction = extinction * cloud_absorption * 0.5;

	float cos_theta = dot(dir, light.dir);
	// a bright forward lobe (the silver lining) and a dim backward one
	float phase = mix(cloud_phase(cos_theta, 0.15), cloud_phase(cos_theta, 0.75), 0.25 * cloud_forward_scatter)
		+ saturate(-cos_theta) * cloud_backscatter;
	// two samples towards the light: how much cloud is above and in front of a point
	float light_y = max(light.dir.y, 0.05);
	vec3 light_step = light.dir * min(thickness * 0.025 / light_y, 0.2);

	int steps = clamp(int((end - start) / (thickness * 0.02)), CUMULUS_MIN_STEPS, clamp(cloud_max_steps, CUMULUS_MIN_STEPS, CUMULUS_MAX_STEPS));
	float step_length = (end - start) / float(steps);
	float t = start + step_length * hash(dir * 4096.0);
	float transmittance = 1.0;
	vec3 color = vec3(0.0);
	float weighted_dist = 0.0;
	float weight = 0.0;
	for (int i = 0; i < steps && t < end; i++) {
		float height = (cloud_point_height(dir, t) - base) / thickness;
		vec2 p = dir.xz * t;
		vec2 uv = (p - wind) / scale;
		vec2 weather_uv = (p - weather_wind) / (scale * 6.7) + vec2(0.37, 0.11);
		float footprint = t * pixel_angle * grazing;
		float lod = log2(footprint / scale * 512.0);
		// the point in the clouds' own frame, which the wind carries along (the puffs with the heaps)
		vec3 cloud_p = vec3(p.x - wind.x, height * thickness, p.y - wind.y);
		CumulusSample s = cumulus_density(cloud_p, uv, weather_uv, height, lod, footprint, erosion);
		if (s.density > 0.0) {
			// Towards the light: the puffs close by, which shade each other, then the heaps further
			// off, softened, or their shadows fall in straight creases
			float od = s.density * 0.5;
			for (int j = 1; j <= 5; j++) {
				vec3 lp = cloud_p + light_step * float(j * j);
				float light_height = lp.y / thickness;
				vec2 light_uv = lp.xz / scale;
				vec2 light_weather_uv = (lp.xz + wind - weather_wind) / (scale * 6.7) + vec2(0.37, 0.11);
				float light_density;
				// deep in the cloud, where little of the light gets out to the eye, the cheap way
				if (j <= 3 && cloud_detailed_lighting && transmittance > 0.3) {
					light_density = cumulus_density(lp, light_uv, light_weather_uv, light_height, lod + 0.5, footprint * 1.5, erosion).density;
				} else {
					vec4 noise;
					light_density = saturate((cumulus_top(light_uv, light_weather_uv, lod + 1.0, noise) - light_height) / 0.3);
				}
				od += light_density * float(2 * j - 1);
			}
			od *= length(light_step) * light_extinction;
			// the light scattered over and over keeps a thick cloud from going dark inside: a few
			// octaves of it, each going deeper and weaker
			float light_transmittance = exp(-od) + exp(-od * 0.25) * 0.5 + exp(-od * 0.06) * 0.25;
			// the puffs bulge: lighter on their crowns, darker in the folds between them
			float bulge = mix(0.75, 1.15, s.puffs);
			// lit from the sky above, so darker underneath and the more the thicker the cloud
			vec3 ambient = light.ambient * mix(0.6, 1.2, height) * bulge;
			ambient = mix(ambient, cloud_storm_color * dot(light.ambient, vec3(0.333)) * 1.2, storm * (1.0 - height * 0.5));
			vec3 lit = light.color * light_transmittance * phase * 1.1 * bulge;
			vec3 radiance = (ambient + lit) * mix(1.0, 0.5, storm);
			radiance += cloud_flash_light(s.density * 2.0, 1.0 - height);

			float step_transmittance = exp(-s.density * extinction * step_length);
			float contribution = transmittance * (1.0 - step_transmittance);
			color += radiance * contribution;
			weighted_dist += t * contribution;
			weight += contribution;
			transmittance *= step_transmittance;
			if (transmittance < 0.01) {
				break;
			}
		}
		// across the empty sky between the heaps in strides, and back to short steps near one
		t += s.outside ? step_length * 2.0 : step_length;
	}
	float alpha = 1.0 - transmittance;
	if (weight > 0.0) {
		dist = weighted_dist / weight;
	}
	// straight alpha, as the other layers
	return alpha > 0.0001 ? vec4(color / alpha, alpha) : vec4(0.0);
}

// The cheap cumulus (cloud_volumetric off): a flat layer shaded as if it had a thickness, heaps
// eroded into puffs, which roll out of the cloud as it billows
vec4 cumulus_flat_layer(vec3 dir, CloudLight light, out float dist) {
	float storm = cloud_storminess;
	dist = cloud_layer_distance(dir, cloud_cumulus_altitude);
	float scale = cloud_cumulus_scale;
	vec2 uv = (dir.xz * dist - cloud_wind_offset_km(1.0)) / scale;
	vec2 uv_dx = dFdx(uv);
	vec2 uv_dy = dFdy(uv);
	vec4 noise = texture(cloud_noise, uv);
	// the weather drifts slower than the clouds, which grow and thin out as they pass through it
	float weather = texture(cloud_noise, (dir.xz * dist - cloud_wind_offset_km(0.6)) / (scale * 6.7) + vec2(0.37, 0.11)).b;
	float coverage = saturate(cloud_cumulus * mix(0.45, 1.5, weather) + storm * 0.15);
	float body = cumulus_body(noise.r, coverage);
	if (body <= 0.0) {
		return vec4(0.0);
	}

	// Billowing: two copies of the puffs flow out of the cloud's core (down the billow's slope,
	// swirling to the side) and take turns, each fading out before it jumps back
	float h = 0.015;
	vec2 slope = vec2(
		textureGrad(cloud_noise, uv + vec2(h, 0.0), uv_dx, uv_dy).r,
		textureGrad(cloud_noise, uv + vec2(0.0, h), uv_dx, uv_dy).r
	) - noise.r;
	// not normalised: a direction that turned on the spot where the billow is flat tore the puffs
	// into streaks
	vec2 outward = -slope / 0.06;
	outward /= max(1.0, length(outward));
	vec2 flow = (outward + vec2(-outward.y, outward.x) * (noise.a - 0.5)) * cloud_billow_strength;
	float billow_time = cloud_evolution_time * CLOUD_BILLOW_RATE + noise.a;
	float phase0 = fract(billow_time);
	float phase1 = fract(billow_time + 0.5);
	vec2 puff_uv = uv * cloud_detail_scale;
	vec2 puff_dx = uv_dx * cloud_detail_scale;
	vec2 puff_dy = uv_dy * cloud_detail_scale;
	float puffs0 = textureGrad(cloud_noise, puff_uv - flow * phase0 * CLOUD_BILLOW_TRAVEL, puff_dx, puff_dy).g;
	float puffs1 = textureGrad(cloud_noise, puff_uv - flow * phase1 * CLOUD_BILLOW_TRAVEL + vec2(0.5), puff_dx, puff_dy).g;
	float puffs = mix(puffs0, puffs1, abs(1.0 - 2.0 * phase0));

	float erosion = mix(0.55, 0.3, storm);
	float density = remap_saturate(body, (1.0 - puffs) * erosion, 1.0);
	if (density <= 0.0) {
		return vec4(0.0);
	}

	// Light through the cloud: the run of the light across the layer's thickness, sampled twice
	float thickness_km = mix(0.8, 4.0, storm);
	float horizontal = length(light.dir.xz);
	vec2 towards_light = horizontal > 0.001 ? light.dir.xz / horizontal : vec2(0.0);
	float reach_km = min(thickness_km * horizontal / max(light.dir.y, 0.08), 6.0);
	vec2 light_uv = towards_light * reach_km / scale;
	float near = cumulus_body(textureGrad(cloud_noise, uv + light_uv * 0.3, uv_dx, uv_dy).r, coverage);
	float far = cumulus_body(textureGrad(cloud_noise, uv + light_uv, uv_dx, uv_dy).r, coverage);
	float optical_depth = (density * 0.6 + near * 0.8 + far * 0.6) * cloud_absorption * thickness_km;
	// multiple scattering keeps a thick cloud from turning black
	float transmittance = max(exp(-optical_depth), exp(-optical_depth * 0.25) * 0.5);
	// overhead it is the base that shows, towards the horizon more of the lit sides and tops
	float side = 1.0 - saturate(dir.y * 1.5);
	transmittance = mix(transmittance, sqrt(transmittance), side);

	float cos_theta = dot(dir, light.dir);
	// on the thin edges, but not on the thinnest, which drew a white outline round the cloud
	float silver_lining = pow(saturate(cos_theta), 6.0) * cloud_forward_scatter * exp(-density * 2.5) * 1.5
		* smoothstep(0.0, 0.35, density);
	float back = saturate(-cos_theta) * cloud_backscatter;
	// the puffs bulge: lighter on their crowns, darker in the folds between them
	float bulge = mix(0.8, 1.1, puffs);
	vec3 lit = light.color * (transmittance * (1.0 + back) * 1.6 * bulge + silver_lining);

	// The edge of a heap nearer the observer shows its base, the far one its sunlit top: where the
	// billow rises along the view, a darker underside
	vec2 view_xz = dir.xz / max(length(dir.xz), 0.001);
	float underside = clamp(dot(outward, -view_xz), -1.0, 1.0) * side;
	lit *= 1.0 - underside * 0.35;
	// seen from below, the thicker the cloud the darker its base
	vec3 ambient = light.ambient * mix(1.15, 0.6, density * (1.0 - side * 0.5)) * bulge * (1.0 - underside * 0.2);
	ambient = mix(ambient, cloud_storm_color * dot(light.ambient, vec3(0.333)) * 1.2, storm * density);
	vec3 color = (ambient + lit) * mix(1.0, 0.45, storm * density);
	color += cloud_flash_light(density, weather);
	float alpha = 1.0 - exp(-density / max(cloud_softness, 0.02));
	return vec4(color, alpha);
}

// Stratus, a grey sheet with soft folds; a storm makes it heavy, dark and lumpy
vec4 stratus_layer(vec3 dir, CloudLight light, out float dist) {
	float storm = cloud_storminess;
	dist = cloud_layer_distance(dir, cloud_stratus_altitude);
	vec2 uv = (dir.xz * dist - cloud_wind_offset_km(0.8)) / (cloud_cumulus_scale * 2.3);
	vec2 uv_dx = dFdx(uv) * 4.0;
	vec2 uv_dy = dFdy(uv) * 4.0;
	float sheet = texture(cloud_noise, uv).b;
	float lumps = textureGrad(cloud_noise, uv * 4.0 + vec2(0.13, 0.71), uv_dx, uv_dy).g;
	float value = sheet * 0.8 + lumps * 0.2;
	float density = remap_saturate(value, 1.0 - cloud_stratus * 1.3, 1.25 - cloud_stratus * 1.05);
	if (density <= 0.0) {
		return vec4(0.0);
	}

	float thickness = saturate(value * 0.8 + storm * ((sheet - 0.4) * 0.6 + (lumps - 0.5) * 0.2));
	float transmittance = exp(-(0.6 + thickness * (1.5 + storm * 3.0)) * cloud_absorption * 0.6);
	// the sun shining through a thin overcast
	float glow = pow(saturate(dot(dir, light.dir)), 12.0) * cloud_forward_scatter * (1.0 - thickness * 0.7);
	vec3 ambient = light.ambient * mix(1.05, 0.6, thickness);
	ambient = mix(ambient, cloud_storm_color * dot(light.ambient, vec3(0.333)) * 1.1, storm);
	vec3 color = (ambient + light.color * (transmittance * 0.9 + glow)) * mix(1.0, 0.5, storm * thickness);
	color += cloud_flash_light(thickness, sheet);
	return vec4(color, 1.0 - exp(-density * 5.0));
}

// Cirrus, thin bright strands high up, drawn out along the wind
vec4 cirrus_layer(vec3 dir, CloudLight light, out float dist) {
	dist = cloud_layer_distance(dir, cloud_cirrus_altitude);
	vec2 p = dir.xz * dist - cloud_wind_offset_km(2.0);
	// The strands lie along the wind and slide along themselves. Turned about the observer, not
	// about the point the drift started from: turning tens of kilometres of drift with the wind
	// swept them across the sky whenever it veered.
	vec2 along = cloud_wind_direction;
	vec2 local = dir.xz * dist + cloud_origin_km;
	vec2 q = vec2(dot(local, along), dot(local, vec2(-along.y, along.x)));
	q.x -= cloud_wind_travel * CLOUD_WIND_KM * 2.0;
	vec2 fibre_uv = vec2(q.x / (cloud_cirrus_scale * 5.0), q.y / cloud_cirrus_scale);
	float fibres = texture(cloud_noise, fibre_uv).a;
	// sharp strands where a pixel spans little of them, a soft veil where it spans a lot (towards the
	// horizon), or they shimmered as they moved
	float across = fwidth(fibre_uv.y) * 512.0;
	float sharpness = mix(3.0, 1.0, saturate(across * 0.5));
	fibres = mix(pow(1.0 - abs(fibres * 2.0 - 1.0), sharpness), 0.4, saturate(across * 0.25 - 0.25));
	float patches = texture(cloud_noise, p / (cloud_cirrus_scale * 2.7) + vec2(0.61, 0.23)).b;
	float density = fibres * remap_saturate(patches, 1.0 - cloud_cirrus, 1.0 - cloud_cirrus * 0.4);
	float glow = pow(saturate(dot(dir, light.dir)), 8.0) * cloud_forward_scatter * 1.5;
	vec3 color = light.ambient * 1.1 + light.color * (0.85 + glow);
	return vec4(color, density * 0.6);
}

// All the clouds, premultiplied
vec4 clouds(vec3 dir, float day_blend, float sunset_blend) {
	vec4 result = vec4(0.0);
	if (cloud_opacity <= 0.001) {
		return result;
	}
	CloudLight light = get_cloud_light(day_blend, sunset_blend, 0.0);
	float dist;
	if (cloud_cirrus > 0.001) {
		vec4 cirrus = cirrus_layer(dir, get_cloud_light(day_blend, sunset_blend, 0.05), dist);
		result = cloud_over(result, cloud_aerial(cirrus, dist, light.haze));
	}
	if (cloud_cumulus > 0.001 || cloud_storminess > 0.001) {
		vec4 cumulus = cloud_volumetric ? cumulus_layer(dir, light, dist) : cumulus_flat_layer(dir, light, dist);
		result = cloud_over(result, cloud_aerial(cumulus, dist, light.haze));
	}
	if (cloud_stratus > 0.001) {
		vec4 stratus = stratus_layer(dir, light, dist);
		result = cloud_over(result, cloud_aerial(stratus, dist, light.haze));
	}
	return result * smoothstep(-0.03, 0.02, dir.y) * cloud_opacity;
}

void sky() {
	vec3 dir = normalize(EYEDIR);

	float sun_alt = custom_sun_dir.y;

	// ALIGNED WITH GDSCRIPT FOR BETTER DAWN/DUSK
	float day_blend = smoothstep(-0.2, day_full_altitude, sun_alt);
	float sunset_blend = smoothstep(-0.2, 0.05, sun_alt) * (1.0 - smoothstep(sunset_fade_start, sunset_fade_end, sun_alt));

	float horizon_t = smoothstep(horizon_height - horizon_softness, horizon_height + horizon_softness, dir.y);
	float zenith_t = pow(saturate(max(dir.y, 0.0)), zenith_curve);

	// Day
	vec3 day_base = mix(lower_sky_color, horizon_color, horizon_t);
	day_base = mix(day_base, zenith_color, zenith_t);
	float day_glow = pow(1.0 - saturate(abs(dir.y - horizon_height) * 2.5), 4.0);
	day_base += horizon_color * day_glow * horizon_glow_strength;

	// Sunset
	vec3 sunset_base = mix(sunset_bottom_color, sunset_horizon_color, horizon_t);
	sunset_base = mix(sunset_base, sunset_zenith_color, zenith_t);
	float sunset_glow = pow(1.0 - saturate(abs(dir.y - horizon_height) * 2.5), 4.0);
	sunset_base += sunset_horizon_color * sunset_glow * horizon_glow_strength * 1.5;

	// Mix Day and Sunset
	day_base = mix(day_base, sunset_base, sunset_blend);
	day_base *= sky_energy;

	// Night
	vec3 night_base = mix(night_lower_sky_color, night_horizon_color, horizon_t);
	night_base = mix(night_base, night_zenith_color, zenith_t);
	float night_glow = pow(1.0 - saturate(abs(dir.y - horizon_height) * 2.5), 4.0);
	night_base += night_horizon_color * night_glow * horizon_glow_strength;
	night_base *= night_sky_energy;

	// The radiance cubemap (and the ambient light from it) only takes the gradient
	if (AT_CUBEMAP_PASS) {
		COLOR = mix(night_base, day_base, day_blend) * gi_tint * gi_energy_multiplier;
	}
#ifdef CLOUDS_HALF_RES
	else if (AT_HALF_RES_PASS) {
		vec4 half_res_clouds = high_quality_sky ? clouds(dir, day_blend, sunset_blend) : vec4(0.0);
		COLOR = half_res_clouds.rgb;
		ALPHA = half_res_clouds.a;
	}
#endif
	else {
	vec3 final_color = mix(night_base, day_base, day_blend);
	float sun_dot = dot(dir, custom_sun_dir);

	if (!high_quality_sky) {
		float sun_disk = smoothstep(0.998, 1.0, sun_dot);
		final_color += sun_color * sun_disk * 5.0;
	} else {

	vec3 active_sun_color = mix(sun_color, sunset_sun_color, sunset_blend);

	vec3 celestial_dir = celestial_matrix * dir;
	if (day_blend < 0.99 && stars_energy > 0.001) {
		vec3 star_p = celestial_dir * 250.0;
		vec3 star_i = floor(star_p);
		vec3 star_f = fract(star_p);
		float star_h = fract(sin(dot(star_i, vec3(12.9898, 78.233, 45.164))) * 43758.5453);
		vec3 star_pos = vec3(fract(star_h * 34.34), fract(star_h * 12.34), fract(star_h * 45.34));
		float star_d = length(star_f - star_pos);
		float star_size = mix(stars_size_min, stars_size_max, fract(star_h * 11.11));
		float star_aa = max(fwidth(star_d) * stars_edge_softness, 0.003);
		float star_core = 1.0 - smoothstep(star_size - star_aa, star_size + star_aa, star_d);
		float star_intensity = star_core * smoothstep(0.95, 0.96, star_h);
		float twinkle = mix(0.3, 1.0, sin(cloud_time * 3.0 + star_h * 100.0) * 0.5 + 0.5);
		float sun_star_occlusion = smoothstep(0.92, 0.9985, sun_dot);
		float stars = star_intensity * twinkle * 8.0 * pow(1.0 - zenith_t, 2.0) * (1.0 - sun_star_occlusion);
		final_color += stars_color * stars * stars_energy * (1.0 - day_blend);
	}

#ifdef CLOUDS_HALF_RES
	vec4 sky_clouds = HALF_RES_COLOR;
#else
	vec4 sky_clouds = clouds(dir, day_blend, sunset_blend);
#endif
	float cloud_mask = sky_clouds.a;

	float sky_visibility = 1.0 - (cloud_mask * sun_cloud_occlusion);
	float horizon_air = 1.0 - smoothstep(atmosphere_horizon_level, atmosphere_horizon_level + atmosphere_height, dir.y);
	horizon_air = pow(saturate(horizon_air), 1.35);

	float atmosphere_light_blend = smoothstep(-0.08, 0.12, sun_alt);
	float low_sun = smoothstep(-0.08, -0.005, sun_alt) * (1.0 - smoothstep(0.06, 0.30, sun_alt));
	float azimuth_alignment = 0.0;
	float dir_xz_len = length(dir.xz);
	float sun_xz_len = length(custom_sun_dir.xz);
	if (dir_xz_len > 0.0001 && sun_xz_len > 0.0001) {
		azimuth_alignment = saturate(dot(dir.xz / dir_xz_len, custom_sun_dir.xz / sun_xz_len));
	}

	vec3 haze_day_color = mix(horizon_color, sunset_horizon_color, sunset_blend * 0.9);
	vec3 haze_color = mix(night_horizon_color, haze_day_color, atmosphere_light_blend);
	float haze_mix = saturate(horizon_air * atmosphere_density * mix(0.04, 0.78, atmosphere_light_blend) * mix(1.0, atmosphere_sunset_boost, sunset_blend));
	final_color = mix(final_color, haze_color, haze_mix * sky_visibility);
	final_color += active_sun_color * pow(azimuth_alignment, 6.0) * horizon_air * low_sun * atmosphere_sun_scatter * sky_visibility;

	vec3 antisolar_dir = -custom_sun_dir;
	float scattering_angle_deg = degrees(acos(clamp(dot(dir, antisolar_dir), -1.0, 1.0)));
	float sun_altitude_deg = degrees(asin(clamp(sun_alt, -1.0, 1.0)));
	float rainbow_day_visibility = day_blend * smoothstep(0.0, 2.0, sun_altitude_deg);
	float rainbow_altitude_visibility = 1.0 - smoothstep(38.0, 42.0, sun_altitude_deg);
	float rainbow_horizon_visibility = smoothstep(-0.02, 0.08, dir.y);
	float rainbow_sky_visibility = smoothstep(0.15, 0.95, sky_visibility);
	float rainbow_visibility = rainbow_intensity * rainbow_day_visibility * rainbow_altitude_visibility * rainbow_horizon_visibility * rainbow_sky_visibility;
	if (rainbow_visibility > 0.001) {
		vec3 primary_rainbow = get_fast_rainbow_color(scattering_angle_deg, 42.0, 1.5);
		vec3 secondary_rainbow = get_fast_rainbow_color(scattering_angle_deg, 51.0, 3.0);
		float alexander_band = smoothstep(43.0, 46.5, scattering_angle_deg) * (1.0 - smoothstep(49.5, 52.5, scattering_angle_deg));
		final_color *= 1.0 - alexander_band * rainbow_visibility * 0.05;
		final_color += (primary_rainbow + secondary_rainbow * rainbow_secondary_intensity) * rainbow_visibility * 2.5;
	}

	// Sun
	vec3 sun_dir_norm = custom_sun_dir;
	vec3 sun_right = normalize(cross(vec3(0.0, 1.0, 0.0), sun_dir_norm));
	if (length(sun_right) < 0.001) sun_right = vec3(1.0, 0.0, 0.0);
	vec3 sun_up = cross(sun_dir_norm, sun_right);

	float sun_x = dot(dir, sun_right);
	float sun_y = dot(dir, sun_up);

	// Vertical flattening (Atmospheric Refraction)
	float sun_flattening = 1.0 + 0.3 * pow(1.0 - saturate(sun_alt * 4.0 + 0.1), 3.0);
	float sun_r2 = sun_x * sun_x + sun_y * sun_y * (sun_flattening * sun_flattening);
	float flattened_sun_dot = sqrt(max(0.0, 1.0 - sun_r2));
	if (sun_dot < 0.0) flattened_sun_dot = -flattened_sun_dot; // Prevent appearing on the opposite hemisphere

	// Dynamic atmospheric blur at the horizon
	float horizon_blur_factor = pow(1.0 - saturate(sun_alt * 5.0 + 0.1), 2.5);

	float disk_radius = 0.015 * sun_disk_size * get_solar_disk_scale(sun_alt);
	// Increase softness massively at the horizon (up to 8x softer)
	float disk_soft = disk_radius * sun_disk_softness * (1.0 + horizon_blur_factor * 8.0);
	float disk = smoothstep(1.0 - disk_radius - disk_soft, 1.0 - disk_radius, flattened_sun_dot);

	float sun_glow_visibility = smoothstep(-0.10, 0.04, sun_alt);
	sun_glow_visibility = pow(sun_glow_visibility, 0.6);

	// Also expand the halo slightly at the horizon to merge with the blurred disk
	float active_halo_size = sun_halo_size * (1.0 + horizon_blur_factor * 1.5);
	float halo = pow(saturate(sun_dot), 1.0 / (0.08 * active_halo_size)) * sun_halo_strength * sun_glow_visibility;
	float atmosphere = pow(saturate(sun_dot), 1.0 / (0.35 * sun_atmosphere_size)) * sun_atmosphere_strength * sun_glow_visibility;

	vec3 sun_body = active_sun_color * sun_energy_scale;

	// Sun extinction at horizon (solid drawing)
	float sun_extinction = mix(1.0, 0.2, pow(1.0 - saturate(sun_alt * 5.0 + 0.1), 2.0));
	final_color += sun_body * disk * sky_visibility * sun_disk_strength * sun_extinction;
	final_color += sun_body * halo * sky_visibility;
	final_color += sun_body * atmosphere * sky_visibility;

	// Moon
	float moon_dot = dot(dir, custom_moon_dir);
	float m_radius = 0.015 * moon_size;
	vec3 final_moon_color = vec3(0.0);
	float moon_alpha = 0.0;

	if (moon_dot > 1.0 - m_radius * 2.0) {
		vec3 up = abs(custom_moon_dir.y) < 0.999 ? vec3(0,1,0) : vec3(1,0,0);
		vec3 right = normalize(cross(up, custom_moon_dir));
		up = cross(custom_moon_dir, right);

		float x = dot(dir, right) / m_radius;
		float y = dot(dir, up) / m_radius;
		float r2 = x*x + y*y;

		if (r2 < 1.0) {
			float moon_mask_val = smoothstep(1.0, 0.9, r2);
			float z = -sqrt(1.0 - r2);
			vec3 N = normalize(x * right + y * up + z * custom_moon_dir);

			float N_dot_L = dot(N, custom_sun_dir);
			float phase_light = smoothstep(-0.1, 0.1, N_dot_L);

			float earth_shadow_radius = m_radius * moon_eclipse_size;
			float umbra_dist = length(dir + custom_sun_dir);
			float umbra = smoothstep(earth_shadow_radius * 0.8, earth_shadow_radius, umbra_dist);

			float light_intensity = phase_light * mix(0.05, 1.0, umbra);

			vec2 moon_uv = vec2(x, y) * 0.5 + 0.5;
			vec3 tex_color = texture(moon_tex, moon_uv).rgb;
			float tex_val = mix(1.0, tex_color.r, step(0.01, tex_color.r + tex_color.g + tex_color.b));

			vec3 earthshine_color = moon_color * 0.1;
			vec3 bright_color = moon_color * 5.0;

			//final_moon_color = mix(earthshine_color, bright_color, light_intensity) * tex_val * 10.0;
			final_moon_color = mix(earthshine_color, bright_color, light_intensity) * tex_val;

			// W noc oswietlony fragment 100%, nieoswietlony 25%
			// W dzien oswietlony fragment ok. 60-80% (leciutko przebija niebo), nieoswietlony 0% (niewidoczny calkiem)
			float lit_alpha = clamp(1.0 - day_blend * 0.3, 0.0, 1.0);
			float unlit_alpha = 0.25 * (1.0 - day_blend);
			moon_alpha = mix(unlit_alpha, lit_alpha, light_intensity) * moon_mask_val;
		}
	}

	float moon_illumination = smoothstep(-0.5, 0.5, dot(custom_sun_dir, -custom_moon_dir));
	float glow_intensity = pow(saturate(moon_dot), 1.0 / (0.1 * moon_glow_size)) * max(0.0, moon_glow_strength);
	vec3 glow_color = moon_color * glow_intensity * (0.1 + 0.9 * moon_illumination) * (1.0 - day_blend * 0.8);

	// The moon's disc is far brighter than the clouds (bright_color), so the share a cloud lets
	// through falls off with its thickness, not linearly - 10% of the disc showed through a full
	// overcast as a grey moon
	float moon_visibility = pow(1.0 - cloud_mask, 4.0);
	final_color = mix(final_color, final_moon_color, moon_alpha * moon_visibility);
	//final_color += glow_color * sky_visibility * 10.0;
	final_color += glow_color * moon_visibility;

	// Clouds (premultiplied). A thin cloud in front of the moon glows around it instead of showing
	// its disc; a thick one takes the corona away as well
	float corona = pow(saturate(moon_dot), 1.0 / (0.02 * moon_glow_size)) * moon_illumination * (1.0 - day_blend);
	float thin_cloud = cloud_mask * (1.0 - cloud_mask) * 4.0;
	final_color = final_color * (1.0 - cloud_mask) + sky_clouds.rgb + moon_color * corona * moon_corona_strength * thin_cloud;
	}

	// A fog layer's: at an elevation of θ the sky takes horizon_fog_sky_affect / sin(θ)^curve of the
	// fog, the terrain's horizon_fog_density at the horizon. Godot mixes its horizon_fog_sky_affect
	// in after this (sky.glsl), so the sky is brought here only up to the rest of it.
	if (!AT_CUBEMAP_PASS && horizon_fog_curve > 0.0 && horizon_fog_density > horizon_fog_sky_affect) {
		float layer_fog = min(horizon_fog_density, horizon_fog_sky_affect / pow(max(dir.y, 0.001), horizon_fog_curve));
		float horizon_fog = 1.0 - (1.0 - layer_fog) / max(1.0 - horizon_fog_sky_affect, 0.001);
		final_color = mix(final_color, horizon_fog_color, clamp(horizon_fog, 0.0, 1.0));
	}

	COLOR = final_color;
	}
}
