@tool
class_name CloudShadowsCompositorEffect
extends CompositorEffect

## The shadows the clouds cast on the scene (cloud_shadows.glsl). Skydome sets params every frame.

const SHADOWS_SHADER: RDShaderFile = preload("cloud_shadows.glsl")
const CLOUD_NOISE_TEXTURE: Texture2D = preload("cloud_noise.png")
const WORKGROUP_SIZE: int = 8
# two mat4 and four vec4, std140
const PARAMS_SIZE: int = 192

## x: cumulus, y: stratus, z: storminess, w: cumulus scale (km)
var amounts: Vector4 = Vector4.ZERO:
    set(value):
        _mutex.lock()
        _amounts = value
        _mutex.unlock()
    get:
        return _amounts
## x: cumulus altitude, y: stratus altitude (km), z: softness, w: absorption
var layers: Vector4 = Vector4(1.5, 0.9, 0.12, 1.6):
    set(value):
        _mutex.lock()
        _layers = value
        _mutex.unlock()
    get:
        return _layers
var wind_direction: Vector2 = Vector2(1.0, 0.0):
    set(value):
        _mutex.lock()
        _wind_direction = value
        _mutex.unlock()
    get:
        return _wind_direction
var motion_time: float = 0.0:
    set(value):
        _mutex.lock()
        _motion_time = value
        _mutex.unlock()
    get:
        return _motion_time
## Towards the sun
var sun_direction: Vector3 = Vector3.UP:
    set(value):
        _mutex.lock()
        _sun_direction = value
        _mutex.unlock()
    get:
        return _sun_direction
## How much of the light a full shadow takes away
var strength: float = 0.0:
    set(value):
        _mutex.lock()
        _strength = value
        _mutex.unlock()
    get:
        return _strength
## Draws the reconstructed world position instead, a grid of 10 m
var debug_world_position: bool = false:
    set(value):
        _mutex.lock()
        _debug_world_position = value
        _mutex.unlock()
    get:
        return _debug_world_position

var _amounts: Vector4 = Vector4.ZERO
var _layers: Vector4 = Vector4(1.5, 0.9, 0.12, 1.6)
var _wind_direction: Vector2 = Vector2(1.0, 0.0)
var _motion_time: float = 0.0
var _sun_direction: Vector3 = Vector3.UP
var _strength: float = 0.0
var _debug_world_position: bool = false

var rd: RenderingDevice
var shader: RID
var pipeline: RID
var depth_sampler: RID
var noise_sampler: RID
var params_buffer: RID
var _mutex: Mutex = Mutex.new()


func _init() -> void:
    effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
    access_resolved_color = true
    access_resolved_depth = true
    enabled = true
    RenderingServer.call_on_render_thread(_initialize_shader)


func _notification(what: int) -> void:
    if what == NOTIFICATION_PREDELETE and rd:
        # Queue only the device and its RIDs: this resource is already being deleted.
        # Freeing a shader also frees its pipeline and cached uniform sets.
        for rid: RID in [shader, depth_sampler, noise_sampler, params_buffer]:
            if rid.is_valid():
                RenderingServer.call_on_render_thread(rd.free_rid.bind(rid))


func _initialize_shader() -> void:
    rd = RenderingServer.get_rendering_device()
    if not rd:
        return
    shader = rd.shader_create_from_spirv(SHADOWS_SHADER.get_spirv())
    if not shader.is_valid():
        return
    var depth_state: RDSamplerState = RDSamplerState.new()
    depth_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
    depth_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
    depth_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
    depth_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
    depth_sampler = rd.sampler_create(depth_state)
    var noise_state: RDSamplerState = RDSamplerState.new()
    noise_state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
    noise_state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
    noise_state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
    noise_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
    noise_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
    noise_sampler = rd.sampler_create(noise_state)
    params_buffer = rd.uniform_buffer_create(PARAMS_SIZE)
    pipeline = rd.compute_pipeline_create(shader)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
    if not rd or not pipeline.is_valid() or not params_buffer.is_valid():
        return
    if callback_type != EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT:
        return

    _mutex.lock()
    var amounts_value := _amounts
    var layers_value := _layers
    var wind_value := _wind_direction
    var motion_value := _motion_time
    var sun_value := _sun_direction
    var strength_value := _strength
    var debug_value := _debug_world_position
    _mutex.unlock()
    if not debug_value and (strength_value <= 0.0 or sun_value.y <= 0.01):
        return
    if not debug_value and amounts_value.x <= 0.001 and amounts_value.y <= 0.001 and amounts_value.z <= 0.001:
        return

    var buffers: RenderSceneBuffersRD = render_data.get_render_scene_buffers() as RenderSceneBuffersRD
    var scene_data: RenderSceneDataRD = render_data.get_render_scene_data() as RenderSceneDataRD
    if not buffers or not scene_data:
        return
    var size: Vector2i = buffers.get_internal_size()
    if size.x == 0 or size.y == 0:
        return
    var noise: RID = RenderingServer.texture_get_rd_texture(CLOUD_NOISE_TEXTURE.get_rid())
    if not noise.is_valid():
        return

    # the projection the depth was written with: Vulkan's flipped Y and reversed 0..1 depth
    var projection: Projection = scene_data.get_cam_projection()
    var params := PackedFloat32Array()
    params.append_array(_projection_floats(projection.inverse()))
    params.append_array(_projection_floats(Projection(scene_data.get_cam_transform())))
    params.append_array([sun_value.x, sun_value.y, sun_value.z, strength_value])
    params.append_array([amounts_value.x, amounts_value.y, amounts_value.z, amounts_value.w])
    params.append_array([layers_value.x, layers_value.y, layers_value.z, layers_value.w])
    params.append_array([wind_value.x, wind_value.y, motion_value, 1.0 if debug_value else 0.0])
    rd.buffer_update(params_buffer, 0, PARAMS_SIZE, params.to_byte_array())

    var x_groups: int = ceili(float(size.x) / WORKGROUP_SIZE)
    var y_groups: int = ceili(float(size.y) / WORKGROUP_SIZE)
    for view: int in buffers.get_view_count():
        var depth: RID = buffers.get_depth_layer(view)
        var color: RID = buffers.get_color_layer(view)
        if not color.is_valid() or not depth.is_valid():
            continue

        var depth_uniform: RDUniform = RDUniform.new()
        depth_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
        depth_uniform.binding = 0
        depth_uniform.add_id(depth_sampler)
        depth_uniform.add_id(depth)

        # each pixel reads and writes only itself, so the colour needs no copy
        var color_uniform: RDUniform = RDUniform.new()
        color_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
        color_uniform.binding = 1
        color_uniform.add_id(color)

        var noise_uniform: RDUniform = RDUniform.new()
        noise_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
        noise_uniform.binding = 2
        noise_uniform.add_id(noise_sampler)
        noise_uniform.add_id(noise)

        var params_uniform: RDUniform = RDUniform.new()
        params_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
        params_uniform.binding = 3
        params_uniform.add_id(params_buffer)

        var uniforms: Array[RDUniform] = [depth_uniform, color_uniform, noise_uniform, params_uniform]
        var uniform_set: RID = UniformSetCacheRD.get_cache(shader, 0, uniforms)
        var compute_list: int = rd.compute_list_begin()
        rd.compute_list_bind_compute_pipeline(compute_list, pipeline)
        rd.compute_list_bind_uniform_set(compute_list, uniform_set, 0)
        rd.compute_list_dispatch(compute_list, x_groups, y_groups, 1)
        rd.compute_list_end()


## Column by column, as a GLSL mat4 reads them
static func _projection_floats(p: Projection) -> PackedFloat32Array:
    return PackedFloat32Array([
        p.x.x, p.x.y, p.x.z, p.x.w,
        p.y.x, p.y.y, p.y.z, p.y.w,
        p.z.x, p.z.y, p.z.z, p.z.w,
        p.w.x, p.w.y, p.w.z, p.w.w,
    ])
