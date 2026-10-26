@tool
class_name Skydome
extends Node

signal time_changed(day: int, time: float)
signal day_changed(day: int)

const SUN_SHAFTS_EFFECT_SCRIPT = preload("SunShaftsCompositorEffect.gd")
const CLOUD_SHADOWS_EFFECT_SCRIPT = preload("CloudShadowsCompositorEffect.gd")
## A change of the time too small to ease into (about a millisecond). It was 0.0001 h - a third of a
## second - so a clock pushed in real time at a few updates a second jumped straight to each one and
## the clouds and their shadows moved in steps.
const TIME_EPSILON_HOURS := 0.0000003
## World seconds the clouds take to turn most of the way into a new wind direction, or to take up a
## new wind speed
const CLOUD_WIND_TURN_SECONDS := 120.0
## A turn left smaller than this (0.01 degree) is made at once
const CLOUD_WIND_SNAP_ANGLE := 0.000175
const FILMIC_SKY_SHADER := preload("res://addons/gnd_skydome/filmic_procedural_sky.gdshader")
const FILMIC_SKY_HALF_RES_SHADER := preload("res://addons/gnd_skydome/filmic_procedural_sky_half_res.gdshader")
const CLOUD_NOISE_TEXTURE := preload("res://addons/gnd_skydome/cloud_noise.png")
const CLOUD_DETAIL_NOISE_TEXTURE := preload("res://addons/gnd_skydome/cloud_detail_noise.png")
const EDITOR_ACCESS_SCRIPT_PATH := "res://addons/gnd_skydome/EditorAccess.gd"
# The fog_density boost of the volumetric fog (vol_fog_density_boost) is tuned for the default fog
# distances below. A fog set to reach further has to be thinner in front of the camera too, so the
# boost follows the current fog distance; at the defaults it is unchanged.
const VOL_FOG_BOOST_DAY_DISTANCE := 470.0
const VOL_FOG_BOOST_NIGHT_DISTANCE := 200.0
# Share of the volumetric fog length a full fog_density boost takes away
const VOL_FOG_LENGTH_SHRINK := 0.8
# The grey an overcast takes the ambient light to. Never brighter than the ambient light itself: a
# night's ambient is a tenth of it, and the fixed grey lit an overcast night up like a dull day.
const OVERCAST_AMBIENT_COLOR := Color(0.38, 0.41, 0.46, 1.0)

var _environment: Environment
var _rendered_day: int = 180
var _rendered_time: float = 12.0
var _time_transition_active: bool = false
var _time_transition_wrapped: bool = false
var _time_transition_target_total_hours: float = 0.0
var _time_transition_target_unwrapped_time: float = 0.0
var _time_transition_speed_hours_per_second: float = 0.0
var _last_cloud_total_hours: float = 0.0
## How far the wind has carried the clouds, summed step by step: a direction times the whole time
## gone by swung them all kilometres away whenever the wind turned
var _cloud_wind_offset: Vector2 = Vector2.ZERO
## The wind direction the clouds follow, turning towards clouds_wind_direction over a while
var _cloud_wind_direction: Vector2 = Vector2.ZERO
## The wind speed they drift at, following the gusts of clouds_wind_strength only slowly: the wind
## up there is steadier than at the ground, and the gusts jerked the clouds along
var _cloud_wind_speed: float = -1.0
## How far they have drifted along their way, however it turned (the cirrus strands slide along it)
var _cloud_wind_travel: float = 0.0
var _cloud_evolution_time: float = 0.0
var _sky_material: ShaderMaterial
var _compositor_effect: SunShaftsCompositorEffect
var _cloud_shadows_effect: CloudShadowsCompositorEffect
var _cloud_origin_km: Vector2 = Vector2.ZERO
var _light: DirectionalLight3D
var _is_ready: bool = false
var _showing_cloud_types: bool = false
var _is_daytime: bool = true
var _day_blend: float = 1.0
var _sunset_blend: float = 0.0
var _camera: Camera3D
var _viewport_size: Vector2 = Vector2.ZERO
var _editor_access = null

func _error(x):
    push_error("[Skydome] "+x)

func _success(x):
    print_rich("[color=green][Skydome][/color] "+x)

## Takes the SkydomeSettings project settings (gnd_skydome/*) over this node's own values on ready.
@export var apply_project_settings: bool = false

@export_node_path("DirectionalLight3D") var directional_light_path: NodePath:
    set(v):
        directional_light_path = v
        _refresh()
@export_node_path("WorldEnvironment") var world_environment_path: NodePath:
    set(v):
        world_environment_path = v
        _refresh()

@export_group("Time & Date")
@export_range(1, 365) var day_of_year: int = 180:
    set(v):
        day_of_year = v
        _request_time_update()
@export_range(0.0, 24.0) var time_of_day: float = 12.0:
    set(v):
        time_of_day = v
        _request_time_update()
@export_range(-90.0, 90.0) var latitude: float = 50.0:
    set(v):
        latitude = v
        _update_sun_transform()
@export var time_transition_duration: float = 1.0

@export_group("Performance")
@export var shader_high_quality_sky: bool = true:
    set(v):
        shader_high_quality_sky = v
        _set_shader_param("high_quality_sky", v)
## Draws the clouds at half the resolution and the rest of the sky in full: cheaper, with slightly
## softer cloud edges
@export var clouds_half_resolution: bool = false:
    set(v):
        clouds_half_resolution = v
        _apply_sky_shader()
## Off - the cumulus are a flat layer shaded as if it had a thickness: far cheaper, flat looking
@export var clouds_volumetric: bool = true:
    set(v):
        clouds_volumetric = v
        _set_shader_param("cloud_volumetric", v)
## The most steps a ray takes through the cumulus: fewer - cheaper, grainier
@export_range(24, 128) var clouds_max_steps: int = 128:
    set(v):
        clouds_max_steps = clampi(v, 24, 128)
        _set_shader_param("cloud_max_steps", clouds_max_steps)
## The puffs of a cumulus shade each other; without it only the heaps do
@export var clouds_detailed_lighting: bool = true:
    set(v):
        clouds_detailed_lighting = v
        _set_shader_param("cloud_detailed_lighting", v)
## The clouds cast their shadows on the scene (a compositor effect)
@export var clouds_ground_shadows: bool = true:
    set(v):
        clouds_ground_shadows = v
        _update_cloud_shadows_effect()
        _update_sun_transform()

@export_group("Sunset", "sunset")
## Sun elevation the sunset colours start to fade at and are gone above. Light reddens noticeably
## only below a few degrees; a wide window (it used to reach 23.6 degrees) keeps a whole winter day
## at mid latitudes orange, where the sun never climbs higher.
@export_range(0.0, 45.0, 0.1, "suffix:°") var sunset_fade_start_elevation: float = 4.0:
    set(v):
        sunset_fade_start_elevation = v
        _sync_sunset_fade()
@export_range(0.0, 45.0, 0.1, "suffix:°") var sunset_fade_end_elevation: float = 10.0:
    set(v):
        sunset_fade_end_elevation = v
        _sync_sunset_fade()
@export_subgroup("Light", "sunset_light")
@export var sunset_light_color: Color = Color(1.0, 0.45, 0.15):
    set(v):
        sunset_light_color = v
        _update_sun_transform()
@export_subgroup("Sky", "shader")
@export var shader_sunset_bottom_color: Color = Color(1.0, 0.5, 0.2, 1):
    set(v): shader_sunset_bottom_color = v; _set_shader_param("sunset_bottom_color", v)
@export var shader_sunset_horizon_color: Color = Color(0.8, 0.2, 0.05, 1):
    set(v): shader_sunset_horizon_color = v; _set_shader_param("sunset_horizon_color", v)
@export var shader_sunset_zenith_color: Color = Color(0.4, 0.3, 0.5, 1):
    set(v): shader_sunset_zenith_color = v; _set_shader_param("sunset_zenith_color", v)
@export var shader_sunset_cloud_color: Color = Color(1.0, 0.4, 0.15, 1):
    set(v): shader_sunset_cloud_color = v; _set_shader_param("sunset_cloud_color", v)

@export_group("Day", "day")
## Sun elevation the day values are reached in full at; below it they blend with the night ones
## (down to 11.5 degrees under the horizon). It used to be 17.5 degrees, which a winter sun at mid
## latitudes stays under for most of the day - an early afternoon then already took a share of the
## night fog, which is many times denser.
@export_range(0.0, 45.0, 0.1, "suffix:°") var day_full_elevation: float = 6.0:
    set(v):
        day_full_elevation = v
        _set_shader_param("day_full_altitude", _get_day_full_altitude())
        _update_sun_transform()
@export_subgroup("Light", "day_light")
@export var day_light_energy: float = 1.28:
    set(v):
        day_light_energy = v
        _update_sun_transform()
@export var day_light_color: Color = Color(1.0, 0.93, 0.85):
    set(v):
        day_light_color = v
        _update_sun_transform()
@export_subgroup("Sky", "shader")
@export var shader_lower_sky_color: Color = Color(0.655, 0.706, 0.79, 1):
    set(v):
        shader_lower_sky_color = v
        _set_shader_param("lower_sky_color", v)
@export var shader_horizon_color: Color = Color(0.832, 0.86, 0.886, 1):
    set(v):
        shader_horizon_color = v
        _set_shader_param("horizon_color", v)
@export var shader_zenith_color: Color = Color(0.2373352, 0.4190016, 0.7890625, 1):
    set(v):
        shader_zenith_color = v
        _set_shader_param("zenith_color", v)
@export var shader_sky_energy: float = 1.0:
    set(v):
        shader_sky_energy = v
        _set_shader_param("sky_energy", v)
@export var shader_horizon_height: float = 0.05:
    set(v):
        shader_horizon_height = v
        _set_shader_param("horizon_height", v)
@export var shader_horizon_softness: float = 0.24:
    set(v):
        shader_horizon_softness = v
        _set_shader_param("horizon_softness", v)
@export var shader_zenith_curve: float = 0.405:
    set(v):
        shader_zenith_curve = v
        _set_shader_param("zenith_curve", v)
@export var shader_horizon_glow_strength: float = 1.004:
    set(v):
        shader_horizon_glow_strength = v
        _set_shader_param("horizon_glow_strength", v)
@export_subgroup("Rainbow", "rainbow")
@export_range(0.0, 2.0, 0.001) var rainbow_intensity: float = 0.0:
    set(v):
        rainbow_intensity = clampf(v, 0.0, 2.0)
        _set_shader_param("rainbow_intensity", rainbow_intensity)
@export_range(0.0, 2.0, 0.001) var rainbow_secondary_intensity: float = 0.35:
    set(v):
        rainbow_secondary_intensity = clampf(v, 0.0, 2.0)
        _set_shader_param("rainbow_secondary_intensity", rainbow_secondary_intensity)
@export_subgroup("Ambient", "day_ambient")
@export var day_ambient_color: Color = Color(0.91, 0.85, 0.69):
    set(v):  day_ambient_color = v; _update_sun_transform()
@export var day_ambient_energy: float = 1.5:
    set(v):  day_ambient_energy = v; _update_sun_transform()
@export var day_ambient_sky_contribution: float = 0.25:
    set(v):  day_ambient_sky_contribution = v; _update_sun_transform()
@export_subgroup("Fog", "day_fog")
@export var day_fog_color: Color = Color(1.0, 0.95, 0.91):
    set(v):  day_fog_color = v; _update_sun_transform()
@export var day_fog_density: float = 0.005:
    set(v):  day_fog_density = v; _update_sun_transform()
@export var day_fog_sky_affect: float = 0.15:
    set(v):  day_fog_sky_affect = v; _update_sun_transform()
@export var day_fog_distance_begin: float = 2.6:
    set(v):  day_fog_distance_begin = v; _update_sun_transform()
@export var day_fog_distance: float = 470.0:
    set(v):  day_fog_distance = v; _update_sun_transform()
@export_subgroup("Volumetric fog", "day_vol_fog")
@export var day_vol_fog_albedo: Color = Color(0.77, 0.74, 0.7):
    set(v):  day_vol_fog_albedo = v; _update_sun_transform()
@export var day_vol_fog_density: float = 0.001:
    set(v):  day_vol_fog_density = v; _update_sun_transform()
@export var day_vol_fog_sky_affect: float = 0.5:
    set(v):  day_vol_fog_sky_affect = v; _update_sun_transform()
@export var day_vol_fog_length: float = 8.0:
    set(v):  day_vol_fog_length = v; _update_sun_transform()
@export var day_vol_fog_ambient_inject: float = 0.04:
    set(v):  day_vol_fog_ambient_inject = v; _update_sun_transform()

@export_group("Night", "night")
@export_subgroup("Light", "night_light")
@export var night_light_color: Color = Color(0.6, 0.8, 1.0):
    set(v):
        night_light_color = v
        _update_sun_transform()
@export var night_light_energy: float = 0.2:
    set(v):
        night_light_energy = v
        _update_sun_transform()
@export_subgroup("Sky", "shader")
@export var shader_night_lower_sky_color: Color = Color(0.03, 0.05, 0.09, 1):
    set(v):
        shader_night_lower_sky_color = v
        _set_shader_param("night_lower_sky_color", v)
@export var shader_night_horizon_color: Color = Color(0.03, 0.05, 0.09, 1):
    set(v):
        shader_night_horizon_color = v
        _set_shader_param("night_horizon_color", v)
@export var shader_night_zenith_color: Color = Color(0.069, 0.08, 0.109, 1.0):
    set(v):
        shader_night_zenith_color = v
        _set_shader_param("night_zenith_color", v)
@export var shader_night_sky_energy: float = 0.3:
    set(v):
        shader_night_sky_energy = v
        _set_shader_param("night_sky_energy", v)
@export var shader_stars_color: Color = Color(1.0, 1.0, 1.0, 1):
    set(v):
        shader_stars_color = v
        _set_shader_param("stars_color", v)
@export var shader_stars_energy: float = 2.0:
    set(v):
        shader_stars_energy = v
        _set_shader_param("stars_energy", v)
@export var shader_stars_size_min: float = 0.01:
    set(v):
        shader_stars_size_min = v
        _set_shader_param("stars_size_min", v)
@export var shader_stars_size_max: float = 0.03:
    set(v):
        shader_stars_size_max = v
        _set_shader_param("stars_size_max", v)
@export var shader_stars_edge_softness: float = 0.25:
    set(v):
        shader_stars_edge_softness = v
        _set_shader_param("stars_edge_softness", v)
@export_subgroup("Ambient", "night_ambient")
@export var night_ambient_color: Color = Color(0.02, 0.03, 0.06):
    set(v):  night_ambient_color = v; _update_sun_transform()
@export var night_ambient_energy: float = 0.1:
    set(v):  night_ambient_energy = v; _update_sun_transform()
@export var night_ambient_sky_contribution: float = 0.8:
    set(v):  night_ambient_sky_contribution = v; _update_sun_transform()
@export_subgroup("Fog", "night_fog")
@export var night_fog_color: Color = Color(0.04, 0.06, 0.12):
    set(v):  night_fog_color = v; _update_sun_transform()
@export var night_fog_density: float = 0.02:
    set(v):  night_fog_density = v; _update_sun_transform()
@export var night_fog_sky_affect: float = 0.15:
    set(v):  night_fog_sky_affect = v; _update_sun_transform()
@export var night_fog_distance_begin: float = 2.6:
    set(v):  night_fog_distance_begin = v; _update_sun_transform()
@export var night_fog_distance: float = 200.0:
    set(v): night_fog_distance = v; _update_sun_transform()
@export_subgroup("Volumetric fog", "night_vol_fog")
@export var night_vol_fog_albedo: Color = Color(0.15, 0.18, 0.25):
    set(v):  night_vol_fog_albedo = v; _update_sun_transform()
@export var night_vol_fog_density: float = 0.05:
    set(v):  night_vol_fog_density = v; _update_sun_transform()
@export var night_vol_fog_ambient_inject: float = 0.1:
    set(v):  night_vol_fog_ambient_inject = v; _update_sun_transform()
@export var night_vol_fog_sky_affect: float = 0.5:
    set(v):  night_vol_fog_sky_affect = v; _update_sun_transform()
@export var night_vol_fog_length: float = 3.0:
    set(v):  night_vol_fog_length = v; _update_sun_transform()

@export_group("Clouds", "clouds")
## How cloudy the sky is. With clouds_auto_types on it picks the kinds of cloud as well: a few
## cumulus and cirrus in a fair sky, heaped cumulus towards the middle, a stratus overcast at the top
@export_range(0.0, 1.0, 0.001) var clouds_coverage: float = 0.25:
    set(v):
        clouds_coverage = clampf(v, 0.0, 1.0)
        _apply_cloud_types()
        _update_sun_transform()
## The clouds before and in a storm: towering cumulonimbus with dark bases, a heavy, lumpy overcast,
## dimmer light
@export_range(0.0, 1.0, 0.001) var clouds_storminess: float = 0.0:
    set(v):
        clouds_storminess = clampf(v, 0.0, 1.0)
        _apply_cloud_types()
        _update_sun_transform()
## The kinds of cloud follow clouds_coverage and clouds_storminess. Off - clouds_cumulus,
## clouds_stratus and clouds_cirrus set them directly (clouds_storminess still applies).
@export var clouds_auto_types: bool = true:
    set(v):
        clouds_auto_types = v
        _apply_cloud_types()
        _update_sun_transform()
## How much of each kind of cloud. With clouds_auto_types on they show what it picked, and moving
## one of them in the editor turns it off.
@export_range(0.0, 1.0, 0.001) var clouds_cumulus: float = 0.25:
    set(v):
        clouds_cumulus = clampf(v, 0.0, 1.0)
        if _showing_cloud_types:
            return
        _take_over_cloud_types()
        _apply_cloud_types()
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var clouds_stratus: float = 0.0:
    set(v):
        clouds_stratus = clampf(v, 0.0, 1.0)
        if _showing_cloud_types:
            return
        _take_over_cloud_types()
        _apply_cloud_types()
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var clouds_cirrus: float = 0.2:
    set(v):
        clouds_cirrus = clampf(v, 0.0, 1.0)
        if _showing_cloud_types:
            return
        _take_over_cloud_types()
        _apply_cloud_types()
@export var clouds_opacity: float = 0.85:
    set(v):
        clouds_opacity = v
        _set_shader_param("cloud_opacity", v)
## Width of a cloud's fading edge: lower - crisper outlines
@export_range(0.01, 1.0, 0.001) var clouds_softness: float = 0.12:
    set(v):
        clouds_softness = v
        _set_shader_param("cloud_softness", v)
@export_range(0.0, 1.0, 0.001) var clouds_light_energy_overcast: float = 0.5:
    set(v):
        clouds_light_energy_overcast = clampf(v, 0.0, 1.0)
        _update_sun_transform()

@export_subgroup("Colors", "clouds_color")
@export var clouds_color_light: Color = Color(1, 0.98, 0.95, 1):
    set(v):
        clouds_color_light = v
        _set_shader_param("cloud_light_color", v)
@export var clouds_color_shadow: Color = Color(0.4, 0.45, 0.55, 1.0):
    set(v):
        clouds_color_shadow = v
        _set_shader_param("cloud_shadow_color", v)
## The bases of storm clouds
@export var clouds_color_storm: Color = Color(0.3, 0.34, 0.37, 1.0):
    set(v):
        clouds_color_storm = v
        _set_shader_param("cloud_storm_color", v)
@export_subgroup("Shadow", "clouds_shadow")
@export var clouds_shadow_angular_distance_clear: float = 0.5:
    set(v):
        clouds_shadow_angular_distance_clear = maxf(v, 0.0)
        clouds_shadow_angular_distance_overcast = maxf(clouds_shadow_angular_distance_overcast, clouds_shadow_angular_distance_clear)
        _update_sun_transform()
@export var clouds_shadow_angular_distance_overcast: float = 15.0:
    set(v):
        clouds_shadow_angular_distance_overcast = maxf(v, clouds_shadow_angular_distance_clear)
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var clouds_shadow_opacity_clear: float = 1.0:
    set(v):
        clouds_shadow_opacity_clear = clampf(v, 0.0, 1.0)
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var clouds_shadow_opacity_overcast: float = 0.8:
    set(v):
        clouds_shadow_opacity_overcast = clampf(v, 0.0, 1.0)
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var clouds_shadow_soften_start: float = 0.28:
    set(v):
        clouds_shadow_soften_start = clampf(v, 0.0, 1.0)
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var clouds_shadow_soften_end: float = 0.9:
    set(v):
        clouds_shadow_soften_end = clampf(v, 0.0, 1.0)
        _update_sun_transform()
@export_subgroup("Ground shadows", "clouds_ground_shadow")
## How much of the light a cloud's full shadow on the ground takes away
@export_range(0.0, 1.0, 0.001) var clouds_ground_shadow_strength: float = 0.6
## Draws the world position the shadows are worked out from (a grid of 10 m) instead of the scene
@export var clouds_ground_shadow_debug: bool = false
@export_subgroup("Motion", "clouds")
## How fast the stars twinkle (the clouds follow clouds_wind_* and clouds_evolution_speed)
@export var clouds_time_scale: float = 6.0:
    set(v):
        clouds_time_scale = v
        _update_cloud_time()
@export var clouds_wind_direction: Vector2 = Vector2(0.8, 0.3):
    set(v):
        clouds_wind_direction = v
        _update_cloud_wind()
## The wind's speed at the ground, in metres a second; the clouds drift at half as much again
@export var clouds_wind_strength: float = 1.0:
    set(v):
        clouds_wind_strength = maxf(v, 0.0)
        _update_cloud_wind()
@export var clouds_wind_speed_multiplier: float = 1.0:
    set(v):
        clouds_wind_speed_multiplier = v
        _update_cloud_wind()
@export var clouds_motion_scale: float = 0.12
## Plays the clouds in the editor, where the time of day stands still and so do they
@export var clouds_preview_in_editor: bool = false
## World seconds a second of the preview plays
@export var clouds_preview_time_scale: float = 60.0
## How fast the clouds billow, in the cloud time the world's seconds advance
@export var clouds_evolution_speed: float = 0.04
## How far the puffs roll out of a cloud as it billows
@export_range(0.0, 2.0, 0.001) var clouds_billow_strength: float = 0.4:
    set(v):
        clouds_billow_strength = v
        _set_shader_param("cloud_billow_strength", v)
@export_subgroup("Size and shape", "clouds")
## Size of one tile of the cumulus noise, in kilometres - the larger the bigger the clouds
@export var clouds_cumulus_scale: float = 9.0:
    set(v):
        clouds_cumulus_scale = maxf(v, 0.1)
        _set_shader_param("cloud_cumulus_scale", clouds_cumulus_scale)
@export var clouds_cirrus_scale: float = 30.0:
    set(v):
        clouds_cirrus_scale = maxf(v, 0.1)
        _set_shader_param("cloud_cirrus_scale", clouds_cirrus_scale)
## Puffs per cumulus noise tile
@export var clouds_detail_scale: float = 3.0:
    set(v):
        clouds_detail_scale = v
        _set_shader_param("cloud_detail_scale", v)
## Layer altitudes above the observer, in kilometres
@export var clouds_cumulus_altitude: float = 1.5:
    set(v):
        clouds_cumulus_altitude = maxf(v, 0.05)
        _set_shader_param("cloud_cumulus_altitude", clouds_cumulus_altitude)
@export var clouds_stratus_altitude: float = 0.9:
    set(v):
        clouds_stratus_altitude = maxf(v, 0.05)
        _set_shader_param("cloud_stratus_altitude", clouds_stratus_altitude)
@export var clouds_cirrus_altitude: float = 8.0:
    set(v):
        clouds_cirrus_altitude = maxf(v, 0.05)
        _set_shader_param("cloud_cirrus_altitude", clouds_cirrus_altitude)
@export_subgroup("Advanced", "clouds")
## Light a cloud swallows on its way through it: higher - darker cores and bases
@export_range(0.0, 8.0, 0.01) var clouds_absorption: float = 1.6:
    set(v):
        clouds_absorption = v
        _set_shader_param("cloud_absorption", v)
## Distance the clouds fade into the horizon haze over, in kilometres
@export var clouds_visibility: float = 80.0:
    set(v):
        clouds_visibility = maxf(v, 1.0)
        _set_shader_param("cloud_visibility", clouds_visibility)
@export var clouds_forward_scatter: float = 1.5:
    set(v):
        clouds_forward_scatter = v
        _set_shader_param("cloud_forward_scatter", v)
@export var clouds_backscatter: float = 0.390:
    set(v):
        clouds_backscatter = v
        _set_shader_param("cloud_backscatter", v)
## Share of the sun's or the moon's light a full cloud cover takes away. Without it an overcast
## night stays moonlit: the clouds cooled the light and softened its shadows, but never dimmed it.
@export_range(0.0, 1.0, 0.01) var clouds_light_occlusion: float = 0.65:
    set(v):
        clouds_light_occlusion = v
        _update_sun_transform()
@export var clouds_sun_occlusion: float = 0.406:
    set(v):
        clouds_sun_occlusion = v
        _set_shader_param("sun_cloud_occlusion", v)

@export_group("Sun", "sun")
@export var sun_day_color: Color = Color(1, 0.98, 0.9, 1):
    set(v):
        sun_day_color = v
        _set_shader_param("sun_color", v)
@export var sun_sunset_color: Color = Color(1.0, 0.4, 0.1, 1):
    set(v): sun_sunset_color = v; _set_shader_param("sunset_sun_color", v)
@export var sun_disk_size: float = 0.04:
    set(v):
        sun_disk_size = v
        _set_shader_param("sun_disk_size", v)
@export_range(0.0, 50.0, 0.01) var sun_seasonal_size_variation: float = 30.0:
    set(v):
        sun_seasonal_size_variation = v
        _set_shader_param("sun_seasonal_size_variation", v)
@export var sun_disk_softness: float = 0.6:
    set(v):
        sun_disk_softness = v
        _set_shader_param("sun_disk_softness", v)
@export var sun_disk_strength: float = 0.6:
    set(v):
        sun_disk_strength = v
        _set_shader_param("sun_disk_strength", v)
@export var sun_halo_size: float = 0.2:
    set(v):
        sun_halo_size = v
        _set_shader_param("sun_halo_size", v)
@export var sun_halo_strength: float = 0.5:
    set(v):
        sun_halo_strength = v
        _set_shader_param("sun_halo_strength", v)
@export var sun_atmosphere_size: float = 0.4:
    set(v):
        sun_atmosphere_size = v
        _set_shader_param("sun_atmosphere_size", v)
@export var sun_atmosphere_strength: float = 0.2:
    set(v):
        sun_atmosphere_strength = v
        _set_shader_param("sun_atmosphere_strength", v)
@export var sun_energy_scale: float = 0.8:
    set(v):
        sun_energy_scale = v
        _set_shader_param("sun_energy_scale", v)

@export_group("Moon", "moon")
@export var moon_texture: Texture2D:
    set(v): moon_texture = v; _set_shader_param("moon_texture", v)
@export var moon_color: Color = Color(0.9, 0.95, 1.0, 1):
    set(v):
        moon_color = v
        _set_shader_param("moon_color", v)
@export var moon_size: float = 1.0:
    set(v):
        moon_size = v
        _set_shader_param("moon_size", v)
@export var moon_glow_strength: float = 0.1:
    set(v):
        moon_glow_strength = v
        _set_shader_param("moon_glow_strength", v)
## The soft corona a thin cloud in front of the moon glows with, gone under a thick cover
@export var moon_corona_strength: float = 0.2:
    set(v):
        moon_corona_strength = v
        _set_shader_param("moon_corona_strength", v)
@export var moon_eclipse_size: float = 0.8:
    set(v):
        moon_eclipse_size = v
        _set_shader_param("moon_eclipse_size", v)
@export_range(0.1, 4.0) var moon_glow_size: float = 1.0:
    set(v):
        moon_glow_size = v
        _set_shader_param("moon_glow_size", v)

@export_group("Sunshafts", "sunshafts")
@export var sunshafts_enabled: bool = true:
    set(v):
        sunshafts_enabled = v
        _update_effect()
@export var sunshafts_distance: float = 3000.0
@export_range(0.0, 4.0, 0.01, "or_greater") var sunshafts_intensity: float = 1.0:
    set(v):
        sunshafts_intensity = v
        _update_effect()
@export var sunshafts_moon_color: Color = Color(0.6, 0.7, 1.0, 1.0):
    set(v):
        sunshafts_moon_color = v
        _update_effect()
@export var sunshafts_shaft_color: Color = Color(0.718, 0.637, 0.379, 1):
    set(v):
        sunshafts_shaft_color = v
        _update_effect()
@export var sunshafts_density: float = 0.485:
    set(v):
        sunshafts_density = v
        _update_effect()
@export var sunshafts_bright_threshold: float = 0.182:
    set(v):
        sunshafts_bright_threshold = v
        _update_effect()
@export var sunshafts_weight: float = 0.0355:
    set(v):
        sunshafts_weight = v
        _update_effect()
@export var sunshafts_decay: float = 0.93:
    set(v):
        sunshafts_decay = v
        _update_effect()
@export var sunshafts_exposure: float = 1.59:
    set(v):
        sunshafts_exposure = v
        _update_effect()
@export var sunshafts_max_radius: float = 1.377:
    set(v):
        sunshafts_max_radius = v
        _update_effect()
@export_subgroup("Clouds", "sunshafts_cloud")
## How much full cloud cover dims the shafts (0 - not at all, 1 - almost completely)
@export_range(0.0, 1.0, 0.001) var sunshafts_cloud_occlusion: float = 0.85:
    set(v):
        sunshafts_cloud_occlusion = clampf(v, 0.0, 1.0)
        _update_effect()
## Shape of that dimming: 1 is linear, below 1 keeps the shafts visible longer under clouds,
## above 1 makes them disappear sooner
@export_range(0.1, 4.0, 0.01) var sunshafts_cloud_falloff: float = 1.0:
    set(v):
        sunshafts_cloud_falloff = maxf(v, 0.1)
        _update_effect()

@export_subgroup("Performance", "sunshafts_perf")
@export_range(4, 100) var sunshafts_perf_sample_count: int = 8:
    set(v):
        sunshafts_perf_sample_count = v
        _update_effect()
@export_range(0.0, 2.0, 0.001) var sunshafts_perf_dither_strength: float = 1.4:
    set(v):
        sunshafts_perf_dither_strength = v
        _update_effect()

@export_group("Storm")
@export_range(0.0, 2.0, 0.01) var storm_flash_sky_energy: float = 0.18:
    set(v):
        storm_flash_sky_energy = maxf(v, 0.0)
        _update_sun_transform()
@export_range(0.0, 2.0, 0.01) var storm_flash_night_sky_energy: float = 0.08:
    set(v):
        storm_flash_night_sky_energy = maxf(v, 0.0)
        _update_sun_transform()
@export_range(0.0, 10.0, 0.01) var storm_flash_light_energy_clear: float = 0.9:
    set(v):
        storm_flash_light_energy_clear = maxf(v, 0.0)
        _update_sun_transform()
@export_range(0.0, 10.0, 0.01) var storm_flash_light_energy_overcast: float = 5.6:
    set(v):
        storm_flash_light_energy_overcast = maxf(v, 0.0)
        _update_sun_transform()
@export var storm_flash_light_color: Color = Color(0.83, 0.89, 1.0, 1.0):
    set(v):
        storm_flash_light_color = v
        _update_sun_transform()
@export var storm_flash_ambient_color: Color = Color(0.76, 0.82, 0.96, 1.0):
    set(v):
        storm_flash_ambient_color = v
        _update_sun_transform()
@export_range(0.0, 2.0, 0.01) var storm_flash_ambient_energy_base: float = 0.28:
    set(v):
        storm_flash_ambient_energy_base = maxf(v, 0.0)
        _update_sun_transform()
@export_range(0.0, 2.0, 0.01) var storm_flash_ambient_energy_overcast_boost: float = 0.35:
    set(v):
        storm_flash_ambient_energy_overcast_boost = maxf(v, 0.0)
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var storm_flash_ambient_blend: float = 0.4:
    set(v):
        storm_flash_ambient_blend = clampf(v, 0.0, 1.0)
        _update_sun_transform()
@export var storm_flash_fog_color: Color = Color(0.74, 0.82, 0.96, 1.0):
    set(v):
        storm_flash_fog_color = v
        _update_sun_transform()
@export var storm_flash_volumetric_color: Color = Color(0.58, 0.66, 0.82, 1.0):
    set(v):
        storm_flash_volumetric_color = v
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var storm_flash_volumetric_blend: float = 0.35:
    set(v):
        storm_flash_volumetric_blend = clampf(v, 0.0, 1.0)
        _update_sun_transform()

@export_group("Fog")
enum FogModeOverride { UNMANAGED, EXPONENTIAL, DEPTH }
@export var fog_mode: FogModeOverride = FogModeOverride.UNMANAGED:
    set(v):
        fog_mode = v
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var fog_density: float = 0.0:
    set(v):
        var next := clampf(v, 0.0, 1.0)
        if absf(fog_density - next) <= 0.0001:
            return
        fog_density = next
        _update_sun_transform()
        _update_effect()
## Extinction per metre a full fog_density adds to the volumetric fog, at the default fog distances
@export_range(0.0, 1.0, 0.001, "or_greater") var vol_fog_density_boost: float = 0.05:
    set(v):
        vol_fog_density_boost = v
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var fog_sky_affect_intensity: float = 1.0:
    set(v):
        fog_sky_affect_intensity = v
        _update_sun_transform()
## The sky's fog thickening towards the horizon as a fog layer's does: at an elevation of θ the
## sky takes the environment's fog_sky_affect / sin(θ)^curve of the fog, up to its fog_density at
## the horizon - what the terrain at the fog's end takes, so nothing there stands out brighter or
## darker than the sky behind it. 0 leaves one fog_sky_affect over the whole sky.
@export_range(0.0, 8.0, 0.01) var fog_sky_horizon_curve: float = 0.0:
    set(v):
        fog_sky_horizon_curve = v
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var vol_fog_sky_affect_intensity: float = 1.0:
    set(v):
        vol_fog_sky_affect_intensity = v
        _update_sun_transform()
@export_range(0.0, 1.0, 0.001) var storm_fog_emission_scale: float = 1.0:
    set(v):
        storm_fog_emission_scale = v
        _update_sun_transform()
        _update_effect()
@export_range(0.0, 1.0, 0.001) var lightning_flash: float = 0.0:
    set(v):
        var next := clampf(v, 0.0, 1.0)
        if absf(lightning_flash - next) <= 0.0001:
            return
        lightning_flash = next
        _update_sun_transform()
        _update_effect()

@export_group("Debug")
@export var force_refresh: bool = false:
    set(v):
        if v:
            _refresh()
            force_refresh = false
@export_range(0.0, 1.0) var moon_phase_debug: float

@export_group("Sky Shader: Atmosphere")
@export var shader_atmosphere_horizon_level: float = -0.035:
    set(v):
        shader_atmosphere_horizon_level = clampf(v, -0.2, 0.2)
        _set_shader_param("atmosphere_horizon_level", shader_atmosphere_horizon_level)
@export var shader_atmosphere_height: float = 0.24:
    set(v):
        shader_atmosphere_height = clampf(v, 0.02, 0.6)
        _set_shader_param("atmosphere_height", shader_atmosphere_height)
@export var shader_atmosphere_density: float = 0.46:
    set(v):
        shader_atmosphere_density = clampf(v, 0.0, 2.0)
        _set_shader_param("atmosphere_density", shader_atmosphere_density)
@export var shader_atmosphere_sun_scatter: float = 0.34:
    set(v):
        shader_atmosphere_sun_scatter = clampf(v, 0.0, 2.0)
        _set_shader_param("atmosphere_sun_scatter", shader_atmosphere_sun_scatter)
@export var shader_atmosphere_sunset_boost: float = 1.35:
    set(v):
        shader_atmosphere_sunset_boost = clampf(v, 0.0, 3.0)
        _set_shader_param("atmosphere_sunset_boost", shader_atmosphere_sunset_boost)

@export_group("Sky Shader: GI (SDFGI Fill)")
@export var gi_day_tint: Color = Color(0.8, 0.75, 0.7, 1.0):
    set(v):
        gi_day_tint = v
        _update_sun_transform()
@export var gi_day_energy: float = 0.6:
    set(v):
        gi_day_energy = v
        _update_sun_transform()
@export var gi_night_tint: Color = Color(0.2, 0.4, 0.8, 1.0):
    set(v):
        gi_night_tint = v
        _update_sun_transform()
@export var gi_night_energy: float = 2.0:
    set(v):
        gi_night_energy = v
        _update_sun_transform()



func _ready() -> void:
    if apply_project_settings:
        for property in SkydomeSettings.PROPERTIES:
            # keep what the property was initialised with where the setting does not exist,
            # which is every exported build (see SkydomeSettings.get_value())
            set(property, SkydomeSettings.get_value(property, get(property)))
    _rendered_day = day_of_year
    _rendered_time = time_of_day
    _is_ready = true

    _refresh()
    set_process(true)


func _exit_tree():
    _remove_sunshafts_compositor_effect()
    _remove_cloud_shadows_effect()

func _process(_delta: float) -> void:
    _recover_after_reload()
    _advance_time_transition(_delta)
    _preview_clouds(_delta)
    _process_cloud_origin()
    _process_cloud_shadows()
    _process_sunshafts()


## The editor reloads a tool script after it is edited: the members that are not exported come back
## empty and _ready() does not run again, so every setter did nothing until the scene was reopened
func _recover_after_reload() -> void:
    if _is_ready or not is_node_ready():
        return
    _rendered_day = day_of_year
    _rendered_time = time_of_day
    _is_ready = true
    _refresh()


func apply_now() -> void:
    _init_sky()
    _request_time_update(true)
    _update_effect()


func apply_wind_now() -> void:
    _update_cloud_wind()

func _refresh() -> void:
    if not is_inside_tree() or not _is_ready:
        return

    _camera = _find_active_camera()
    _environment = _get_environment()
    _light = _get_directional_light()

    _install_sunshafts_compositor_effect()
    _remove_cloud_shadows_effect()
    _update_cloud_shadows_effect()
    _init_sky()
    _update_sun_transform()
    _update_cloud_time()
    _update_cloud_wind()
    _update_effect()

    _success("(Re)Initialized")


## How much cumulus (x), stratus (y) and cirrus (z) there is
func _get_cloud_types() -> Vector3:
    if not clouds_auto_types:
        return Vector3(clouds_cumulus, clouds_stratus, clouds_cirrus)
    var coverage := clouds_coverage
    var storm := clouds_storminess
    # Cumulus heap up towards the middle and give way to a stratus overcast near the top, unless a
    # storm keeps them towering in it. A few cirrus in a fair sky, more ahead of a storm.
    var stratus := clampf(smoothstep(0.55, 0.95, coverage) + storm * coverage * 0.4, 0.0, 1.0)
    var cumulus := clampf(
        coverage * (1.0 - smoothstep(0.7, 1.0, coverage) * 0.6 * (1.0 - storm)) + storm * 0.25, 0.0, 1.0)
    var cirrus := clampf(
        0.35 * smoothstep(0.02, 0.2, coverage) * (1.0 - smoothstep(0.5, 0.85, coverage))
        + storm * 0.4 * (1.0 - stratus), 0.0, 1.0)
    return Vector3(cumulus, stratus, cirrus)


## A kind of cloud set by hand in the editor takes over from clouds_auto_types, which ignored it
func _take_over_cloud_types() -> void:
    if clouds_auto_types and _is_ready and Engine.is_editor_hint():
        clouds_auto_types = false


func _apply_cloud_types() -> void:
    if not _sky_material:
        return
    var types := _get_cloud_types()
    if clouds_auto_types:
        # the sliders show the kinds the coverage picked
        _showing_cloud_types = true
        clouds_cumulus = types.x
        clouds_stratus = types.y
        clouds_cirrus = types.z
        _showing_cloud_types = false
    _sky_material.set_shader_parameter("cloud_cumulus", types.x)
    _sky_material.set_shader_parameter("cloud_stratus", types.y)
    _sky_material.set_shader_parameter("cloud_cirrus", types.z)
    _sky_material.set_shader_parameter("cloud_storminess", clouds_storminess)


## The share of the sky the clouds cover - cirrus are too thin to count
func _get_final_cloud_density() -> float:
    var types := _get_cloud_types()
    return clampf(1.0 - (1.0 - types.x) * (1.0 - types.y), 0.0, 1.0)


func _get_sky_shader() -> Shader:
    return FILMIC_SKY_HALF_RES_SHADER if clouds_half_resolution else FILMIC_SKY_SHADER


## render_mode (the half resolution pass) cannot follow a uniform, so it takes the other shader
func _apply_sky_shader() -> void:
    if not _sky_material:
        return
    _sky_material.shader = _get_sky_shader()
    _sync_sky_shader_params()
    _update_sun_transform()


func _apply_cloud_light_response(light: DirectionalLight3D) -> void:
    if not light:
        return
    var final_cloud_density := _get_final_cloud_density()
    var soften_start := minf(clouds_shadow_soften_start, clouds_shadow_soften_end)
    var soften_end := maxf(clouds_shadow_soften_start, clouds_shadow_soften_end)
    var shadow_soften := smoothstep(soften_start, soften_end, final_cloud_density)
    light.light_angular_distance = lerpf(
        clouds_shadow_angular_distance_clear,
        clouds_shadow_angular_distance_overcast,
        shadow_soften
    )
    light.shadow_opacity = lerpf(
        clouds_shadow_opacity_clear,
        clouds_shadow_opacity_overcast,
        shadow_soften
    )



func _get_directional_light() -> DirectionalLight3D:
    if not is_inside_tree(): return null
    if not directional_light_path.is_empty():
        return get_node_or_null(directional_light_path) as DirectionalLight3D
    else:
        return null

func _get_world_environment() -> WorldEnvironment:
    if not world_environment_path.is_empty():
        return get_node_or_null(world_environment_path)
    return null

func _get_environment() -> Environment:
    var world_environment := _get_world_environment()
    if world_environment:
        return world_environment.environment
    return null


func _get_editor_access():
    if _editor_access != null:
        return _editor_access
    if not Engine.is_editor_hint():
        return null
    _editor_access = load(EDITOR_ACCESS_SCRIPT_PATH)
    return _editor_access

func _get_compositor() -> Compositor:
    var we := _get_world_environment()
    if we and "compositor" in we:
        if we.compositor: return we.compositor

    if Engine.is_editor_hint():
        var editor_camera = _get_editor_access().get_editor_camera_3d(0) if _get_editor_access() != null else null
        if editor_camera and "compositor" in editor_camera:
            return editor_camera.compositor
        return null

    var vp := get_viewport()
    if vp:
        var cam := vp.get_camera_3d()
        if cam and "compositor" in cam:
            return cam.compositor

    var camera := _find_active_camera()
    return camera.compositor if camera else null

func _set_compositor(compositor: Compositor):
    var we := _get_world_environment()
    if we and "compositor" in we:
        we.compositor = compositor
        return

    if Engine.is_editor_hint():
        var editor_camera = _get_editor_access().get_editor_camera_3d(0) if _get_editor_access() != null else null
        if editor_camera and "compositor" in editor_camera:
            editor_camera.compositor = compositor
        return

    var vp := get_viewport()
    if vp:
        var cam := vp.get_camera_3d()
        if cam and "compositor" in cam:
            cam.compositor = compositor
            return

    var camera := _find_active_camera()
    if camera and "compositor" in camera:
        camera.compositor = compositor
func _init_sky() -> void:
    if not _environment:
        return

    _environment.sky = Sky.new()
    _environment.background_mode = Environment.BG_SKY

    if not _sky_material:
        _sky_material = ShaderMaterial.new()
    _sky_material.shader = _get_sky_shader()

    _environment.sky.sky_material = _sky_material

    _sync_sky_shader_params()
    _reset_cloud_time_tracking()


func _get_day_full_altitude() -> float:
    return sin(deg_to_rad(day_full_elevation))


## The fade window as the sine of the elevation, which is what the sun altitude is compared in
func _get_sunset_fade_start() -> float:
    return sin(deg_to_rad(sunset_fade_start_elevation))


func _get_sunset_fade_end() -> float:
    return sin(deg_to_rad(maxf(sunset_fade_end_elevation, sunset_fade_start_elevation + 0.1)))


func _sync_sunset_fade() -> void:
    _set_shader_param("sunset_fade_start", _get_sunset_fade_start())
    _set_shader_param("sunset_fade_end", _get_sunset_fade_end())
    _update_sun_transform()


func _set_shader_param(param_name: String, value: Variant) -> void:
    if _sky_material:
        _sky_material.set_shader_parameter(param_name, value)

func _sync_sky_shader_params() -> void:
    if not _sky_material:
        return

    _sky_material.set_shader_parameter("lower_sky_color", shader_lower_sky_color)
    _sky_material.set_shader_parameter("horizon_color", shader_horizon_color)
    _sky_material.set_shader_parameter("zenith_color", shader_zenith_color)
    _sky_material.set_shader_parameter("sky_energy", shader_sky_energy)
    _sky_material.set_shader_parameter("horizon_height", shader_horizon_height)
    _sky_material.set_shader_parameter("horizon_softness", shader_horizon_softness)
    _sky_material.set_shader_parameter("zenith_curve", shader_zenith_curve)
    _sky_material.set_shader_parameter("horizon_glow_strength", shader_horizon_glow_strength)
    _sky_material.set_shader_parameter("atmosphere_horizon_level", shader_atmosphere_horizon_level)
    _sky_material.set_shader_parameter("atmosphere_height", shader_atmosphere_height)
    _sky_material.set_shader_parameter("atmosphere_density", shader_atmosphere_density)
    _sky_material.set_shader_parameter("atmosphere_sun_scatter", shader_atmosphere_sun_scatter)
    _sky_material.set_shader_parameter("atmosphere_sunset_boost", shader_atmosphere_sunset_boost)
    _sky_material.set_shader_parameter("day_full_altitude", _get_day_full_altitude())
    _sky_material.set_shader_parameter("sunset_fade_start", _get_sunset_fade_start())
    _sky_material.set_shader_parameter("sunset_fade_end", _get_sunset_fade_end())
    _sky_material.set_shader_parameter("rainbow_intensity", rainbow_intensity)
    _sky_material.set_shader_parameter("rainbow_secondary_intensity", rainbow_secondary_intensity)
    _sky_material.set_shader_parameter("high_quality_sky", shader_high_quality_sky)
    _sky_material.set_shader_parameter("cloud_volumetric", clouds_volumetric)
    _sky_material.set_shader_parameter("cloud_max_steps", clouds_max_steps)
    _sky_material.set_shader_parameter("cloud_detailed_lighting", clouds_detailed_lighting)
    _sky_material.set_shader_parameter("cloud_origin_km", _cloud_origin_km)

    _sky_material.set_shader_parameter("sunset_bottom_color", shader_sunset_bottom_color)
    _sky_material.set_shader_parameter("sunset_horizon_color", shader_sunset_horizon_color)
    _sky_material.set_shader_parameter("sunset_zenith_color", shader_sunset_zenith_color)
    _sky_material.set_shader_parameter("sunset_cloud_color", shader_sunset_cloud_color)
    _sky_material.set_shader_parameter("sunset_sun_color", sun_sunset_color)

    _sky_material.set_shader_parameter("night_lower_sky_color", shader_night_lower_sky_color)
    _sky_material.set_shader_parameter("night_horizon_color", shader_night_horizon_color)
    _sky_material.set_shader_parameter("night_zenith_color", shader_night_zenith_color)
    _sky_material.set_shader_parameter("night_sky_energy", shader_night_sky_energy)
    _sky_material.set_shader_parameter("stars_color", shader_stars_color)
    _sky_material.set_shader_parameter("stars_energy", shader_stars_energy)
    _sky_material.set_shader_parameter("stars_size_min", shader_stars_size_min)
    _sky_material.set_shader_parameter("stars_size_max", shader_stars_size_max)
    _sky_material.set_shader_parameter("stars_edge_softness", shader_stars_edge_softness)

    _sky_material.set_shader_parameter("sun_color", sun_day_color)
    _sky_material.set_shader_parameter("sun_disk_size", sun_disk_size)
    _sky_material.set_shader_parameter("sun_seasonal_size_variation", sun_seasonal_size_variation)
    _sky_material.set_shader_parameter("sun_disk_softness", sun_disk_softness)
    _sky_material.set_shader_parameter("sun_disk_strength", sun_disk_strength)
    _sky_material.set_shader_parameter("sun_halo_size", sun_halo_size)
    _sky_material.set_shader_parameter("sun_halo_strength", sun_halo_strength)
    _sky_material.set_shader_parameter("sun_atmosphere_size", sun_atmosphere_size)
    _sky_material.set_shader_parameter("sun_atmosphere_strength", sun_atmosphere_strength)
    _sky_material.set_shader_parameter("sun_energy_scale", sun_energy_scale)

    _sky_material.set_shader_parameter("moon_color", moon_color)
    _sky_material.set_shader_parameter("moon_size", moon_size)
    _sky_material.set_shader_parameter("moon_glow_strength", moon_glow_strength)
    _sky_material.set_shader_parameter("moon_corona_strength", moon_corona_strength)
    _sky_material.set_shader_parameter("moon_eclipse_size", moon_eclipse_size)
    _sky_material.set_shader_parameter("moon_glow_size", moon_glow_size)
    _sky_material.set_shader_parameter("moon_texture", moon_texture)

    _sky_material.set_shader_parameter("cloud_noise", CLOUD_NOISE_TEXTURE)
    _sky_material.set_shader_parameter("cloud_detail_noise", CLOUD_DETAIL_NOISE_TEXTURE)
    _sky_material.set_shader_parameter("cloud_cumulus_scale", clouds_cumulus_scale)
    _sky_material.set_shader_parameter("cloud_cirrus_scale", clouds_cirrus_scale)
    _sky_material.set_shader_parameter("cloud_detail_scale", clouds_detail_scale)
    _sky_material.set_shader_parameter("cloud_cumulus_altitude", clouds_cumulus_altitude)
    _sky_material.set_shader_parameter("cloud_stratus_altitude", clouds_stratus_altitude)
    _sky_material.set_shader_parameter("cloud_cirrus_altitude", clouds_cirrus_altitude)
    _sky_material.set_shader_parameter("cloud_billow_strength", clouds_billow_strength)
    _sky_material.set_shader_parameter("cloud_absorption", clouds_absorption)
    _sky_material.set_shader_parameter("cloud_visibility", clouds_visibility)
    _sky_material.set_shader_parameter("cloud_softness", clouds_softness)
    _sky_material.set_shader_parameter("cloud_opacity", clouds_opacity)
    _sky_material.set_shader_parameter("cloud_light_color", clouds_color_light)
    _sky_material.set_shader_parameter("cloud_shadow_color", clouds_color_shadow)
    _sky_material.set_shader_parameter("cloud_storm_color", clouds_color_storm)
    _sky_material.set_shader_parameter("cloud_forward_scatter", clouds_forward_scatter)
    _sky_material.set_shader_parameter("cloud_backscatter", clouds_backscatter)
    _sky_material.set_shader_parameter("sun_cloud_occlusion", clouds_sun_occlusion)

    _sky_material.set_shader_parameter("cloud_time", _get_cloud_time_value())
    _sky_material.set_shader_parameter("cloud_wind_offset", _cloud_wind_offset)
    _sky_material.set_shader_parameter("cloud_wind_travel", _cloud_wind_travel)
    _sky_material.set_shader_parameter("cloud_evolution_time", _cloud_evolution_time)
    _apply_cloud_wind_params()
    _apply_cloud_types()

func _get_cloud_time_value() -> float:
    return ((float(_rendered_day - 1) * 24.0) + _rendered_time) * clouds_time_scale


func _get_rendered_total_hours() -> float:
    return float(_rendered_day) * 24.0 + _rendered_time


func _reset_cloud_time_tracking() -> void:
    _last_cloud_total_hours = _get_rendered_total_hours()
    _push_cloud_motion()


func _update_cloud_time(current_total_hours: float = INF) -> void:
    if is_inf(current_total_hours):
        current_total_hours = _get_rendered_total_hours()
    var delta_hours := current_total_hours - _last_cloud_total_hours
    _last_cloud_total_hours = current_total_hours
    var delta_world_seconds := delta_hours * 3600.0

    if absf(delta_world_seconds) > 0.0001:
        _advance_cloud_motion(delta_world_seconds)

    _set_shader_param("cloud_time", _get_cloud_time_value())
    _push_cloud_motion()


func _preview_clouds(delta: float) -> void:
    if not clouds_preview_in_editor or not Engine.is_editor_hint() or not _is_ready:
        return
    _advance_cloud_motion(delta * clouds_preview_time_scale)
    _push_cloud_motion()


## The clouds drift on and billow over world_seconds, the direction they drift in turning towards
## the wind's
func _advance_cloud_motion(world_seconds: float) -> void:
    var target := _get_cloud_wind_direction()
    var easing := 1.0 - exp(-absf(world_seconds) / CLOUD_WIND_TURN_SECONDS)
    # an easing that never arrives kept turning them by a hair for ever
    if _cloud_wind_direction == Vector2.ZERO or absf(_cloud_wind_direction.angle_to(target)) < CLOUD_WIND_SNAP_ANGLE:
        _cloud_wind_direction = target
    else:
        _cloud_wind_direction = _cloud_wind_direction.slerp(target, easing).normalized()
    var target_speed := _get_cloud_wind_speed()
    if _cloud_wind_speed < 0.0:
        _cloud_wind_speed = target_speed
    else:
        _cloud_wind_speed = lerpf(_cloud_wind_speed, target_speed, easing)
    var travel := world_seconds * _cloud_wind_speed * clouds_motion_scale
    _cloud_wind_offset += _cloud_wind_direction * travel
    _cloud_wind_travel += travel
    _cloud_evolution_time += world_seconds * clouds_evolution_speed


func _push_cloud_motion() -> void:
    _set_shader_param("cloud_wind_offset", _cloud_wind_offset)
    _set_shader_param("cloud_wind_travel", _cloud_wind_travel)
    _set_shader_param("cloud_wind_direction", _get_cloud_drift_direction())
    _set_shader_param("cloud_evolution_time", _cloud_evolution_time)


func _get_cloud_drift_direction() -> Vector2:
    return _cloud_wind_direction if _cloud_wind_direction != Vector2.ZERO else _get_cloud_wind_direction()


func _get_cloud_wind_speed() -> float:
    return maxf(clouds_wind_strength, 0.0) * clouds_wind_speed_multiplier


func _get_cloud_wind_direction() -> Vector2:
    if clouds_wind_direction.length_squared() <= 0.000001:
        return Vector2(1.0, 0.0)
    return clouds_wind_direction.normalized()


func _apply_cloud_wind_params() -> void:
    _sky_material.set_shader_parameter("cloud_wind_direction", _get_cloud_drift_direction())


func _update_cloud_wind() -> void:
    if _sky_material:
        _apply_cloud_wind_params()


func _request_time_update(snap: bool = false) -> void:
    if not is_inside_tree():
        return
    var target_hours := float(day_of_year) * 24.0 + time_of_day
    var current_hours := float(_rendered_day) * 24.0 + _rendered_time
    var same_day_wrap := day_of_year == _rendered_day and absf(time_of_day - _rendered_time) > 12.0

    if Engine.is_editor_hint() or time_transition_duration <= 0.0 or snap:
        _stop_time_transition()
        _apply_total_hours(target_hours)
        return

    if same_day_wrap:
        var wrapped_target_time := _rendered_time + _get_wrapped_time_delta(_rendered_time, time_of_day)
        var wrapped_delta := wrapped_target_time - _rendered_time
        if absf(wrapped_delta) <= TIME_EPSILON_HOURS:
            _stop_time_transition()
            _apply_wrapped_time_of_day(wrapped_target_time)
            return
        _time_transition_wrapped = true
        _time_transition_target_unwrapped_time = wrapped_target_time
        _time_transition_speed_hours_per_second = wrapped_delta / time_transition_duration
        _time_transition_active = true
        return

    var total_delta := target_hours - current_hours
    if absf(total_delta) <= TIME_EPSILON_HOURS:
        _stop_time_transition()
        _apply_total_hours(target_hours)
        return
    _time_transition_wrapped = false
    _time_transition_target_total_hours = target_hours
    _time_transition_speed_hours_per_second = total_delta / time_transition_duration
    _time_transition_active = true


func _get_wrapped_time_delta(from_time: float, to_time: float) -> float:
    return wrapf((to_time - from_time) + 12.0, 0.0, 24.0) - 12.0


func _advance_time_transition(delta: float) -> void:
    if not _time_transition_active or delta <= 0.0:
        return

    var step := absf(_time_transition_speed_hours_per_second) * delta
    if _time_transition_wrapped:
        var next_unwrapped_time := move_toward(_rendered_time, _time_transition_target_unwrapped_time, step)
        _apply_wrapped_time_of_day(next_unwrapped_time)
        if absf(next_unwrapped_time - _time_transition_target_unwrapped_time) <= TIME_EPSILON_HOURS:
            _stop_time_transition()
        return

    var current_hours := float(_rendered_day) * 24.0 + _rendered_time
    var next_total_hours := move_toward(current_hours, _time_transition_target_total_hours, step)
    _apply_total_hours(next_total_hours)
    if absf(next_total_hours - _time_transition_target_total_hours) <= TIME_EPSILON_HOURS:
        _stop_time_transition()


func _stop_time_transition() -> void:
    _time_transition_active = false
    _time_transition_wrapped = false
    _time_transition_speed_hours_per_second = 0.0


func _apply_wrapped_time_of_day(unwrapped_time: float) -> void:
    _rendered_day = day_of_year
    _rendered_time = wrapf(unwrapped_time, 0.0, 24.0)
    _update_sun_transform()
    _update_cloud_time(float(day_of_year) * 24.0 + unwrapped_time)
    time_changed.emit(_rendered_day, _rendered_time)

func _apply_total_hours(total_hours: float) -> void:
    var day_new = int(floor(total_hours / 24.0))
    var new_time = fmod(total_hours, 24.0)
    if day_new != _rendered_day:
        day_changed.emit(day_new)
    _rendered_day = day_new
    _rendered_time = new_time

    _update_sun_transform()
    _update_cloud_time(total_hours)
    time_changed.emit(_rendered_day, _rendered_time)

func _update_sun_transform() -> void:
    if not is_inside_tree():
        return

    var light = _get_directional_light()
    var day_current = float(_rendered_day) + _rendered_time / 24.0
    var moon_phase = fmod( day_current / 29.53, 1.0)
    moon_phase_debug = moon_phase

    var theta_sun = deg_to_rad(360.0 / 365.0 * ( day_current + 10.0))
    var declination_sun = deg_to_rad(-23.45) * cos(theta_sun)

    var theta_moon = theta_sun - moon_phase * TAU
    var declination_moon = deg_to_rad(-23.45) * cos(theta_moon) + deg_to_rad(5.14) * sin(theta_moon)

    var hour_angle = deg_to_rad(15.0 * (_rendered_time - 12.0))
    var lat_rad = deg_to_rad(latitude)

    var get_dir = func(ha: float, dec: float) -> Vector3:
        var y = sin(lat_rad) * sin(dec) + cos(lat_rad) * cos(dec) * cos(ha)
        var x = -cos(dec) * sin(ha)
        var z = sin(lat_rad) * cos(dec) * cos(ha) - cos(lat_rad) * sin(dec)
        return Vector3(x, y, z).normalized()


    var sun_dir = get_dir.call(hour_angle, declination_sun)
    var moon_hour_angle = hour_angle - moon_phase * TAU
    var moon_dir = get_dir.call(moon_hour_angle, declination_moon)

    var sidereal_time = deg_to_rad( day_current * 360.0 + _rendered_time * 15.0)
    var celestial_basis = Basis()
    celestial_basis = celestial_basis.rotated(Vector3.RIGHT, lat_rad - PI / 2.0)
    celestial_basis = celestial_basis.rotated(Vector3.UP, -sidereal_time)

    _set_shader_param("custom_sun_dir", sun_dir)
    _set_shader_param("custom_moon_dir", moon_dir)
    _set_shader_param("celestial_matrix", celestial_basis)
    _set_shader_param("rendered_day_of_year", float(_rendered_day))
    _set_shader_param("rendered_time_of_day", _rendered_time)
    _set_shader_param("observer_latitude_deg", latitude)

    var dir_to_basis = func(dir: Vector3) -> Basis:
        var up = Vector3.UP
        if abs(dir.y) > 0.999:
            up = Vector3.RIGHT
        var right = up.cross(dir).normalized()
        var new_up = dir.cross(right).normalized()
        return Basis(right, new_up, dir)

    var s_alt = sun_dir.y
    var m_alt = moon_dir.y

    _day_blend = smoothstep(-0.2, _get_day_full_altitude(), s_alt)
    _sunset_blend = smoothstep(-0.2, 0.05, s_alt) * (
        1.0 - smoothstep(_get_sunset_fade_start(), _get_sunset_fade_end(), s_alt)
    )

    var sun_energy = day_light_energy * smoothstep(-0.05, 0.08, s_alt)
    var moon_energy = night_light_energy * smoothstep(0.0, 0.05, m_alt) * (1.0 - smoothstep(-0.1, 0.0, s_alt))

    if sun_energy >= moon_energy:
        if light:
            light.global_transform.basis = dir_to_basis.call(sun_dir)
            light.light_color = day_light_color.lerp(sunset_light_color, _sunset_blend)
            light.light_energy = sun_energy
        _is_daytime = true
    else:
        if light:
            light.global_transform.basis = dir_to_basis.call(moon_dir)
            light.light_color = night_light_color
            light.light_energy = moon_energy
        _is_daytime = false

    _set_shader_param("gi_tint", gi_night_tint.lerp(gi_day_tint, _day_blend))
    _set_shader_param("gi_energy_multiplier", lerp(gi_night_energy, gi_day_energy, _day_blend) + _sunset_blend * 0.5)

    if _environment:
        var env = _environment
        env.ambient_light_color =  night_ambient_color.lerp( day_ambient_color, _day_blend)
        env.ambient_light_energy = lerp( night_ambient_energy,  day_ambient_energy, pow(_day_blend, 0.5)) + _sunset_blend * 0.8

        var fog_day_mix =  night_fog_color.lerp( day_fog_color, _day_blend)
        match fog_mode:
            FogModeOverride.EXPONENTIAL:
                env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
            FogModeOverride.DEPTH:
                env.fog_mode = Environment.FOG_MODE_DEPTH
        env.fog_light_color = fog_day_mix.lerp(sunset_light_color, _sunset_blend * 0.5)
        env.fog_density = lerp( night_fog_density,  day_fog_density, _day_blend)
        env.fog_sky_affect = lerp( night_fog_sky_affect,  day_fog_sky_affect, _day_blend)
        env.fog_depth_begin = lerp( night_fog_distance_begin,  day_fog_distance_begin, _day_blend)
        env.fog_depth_end = lerp(night_fog_distance,  day_fog_distance, _day_blend)

        var vol_day_mix =  night_vol_fog_albedo.lerp( day_vol_fog_albedo, _day_blend)
        env.volumetric_fog_albedo = vol_day_mix.lerp(sunset_light_color, _sunset_blend * 0.3)

        var current_vol_fog_density = lerp( night_vol_fog_density,  day_vol_fog_density, _day_blend)
        env.volumetric_fog_density = current_vol_fog_density

        env.volumetric_fog_sky_affect = lerp( night_vol_fog_sky_affect,  day_vol_fog_sky_affect, _day_blend)
        env.volumetric_fog_length = lerp( night_vol_fog_length,  day_vol_fog_length, _day_blend)
        env.volumetric_fog_ambient_inject = lerp( night_vol_fog_ambient_inject,  day_vol_fog_ambient_inject, _day_blend)

        _apply_state_params(env, light)
    else:
        _apply_state_params(null, light)
    _apply_cloud_light_response(light)
    # Sunshafts fade with cloud coverage and day blend, which change here.
    _update_effect()


func _apply_state_params(env: Environment, light: DirectionalLight3D) -> void:
    var current_lightning_flash := clampf(lightning_flash, 0.0, 1.0)
    var current_storm_fog_emission_scale := clampf(storm_fog_emission_scale, 0.0, 1.0)

    var base_fog_density := lerpf(night_fog_density, day_fog_density, _day_blend)
    var base_vol_fog_density := lerpf(night_vol_fog_density, day_vol_fog_density, _day_blend)

    var fog_density_boost := clampf(fog_density, 0.0, 1.0)
    var vol_fog_boost_distance_scale := (
        lerpf(VOL_FOG_BOOST_NIGHT_DISTANCE, VOL_FOG_BOOST_DAY_DISTANCE, _day_blend)
        / maxf(lerpf(night_fog_distance, day_fog_distance, _day_blend), 1.0)
    )
    var current_vol_fog_density_boost := clampf(
        fog_density * vol_fog_density_boost * vol_fog_boost_distance_scale, 0.0, 1.0
    )
    var current_fog_density := clampf(base_fog_density + fog_density_boost, 0.0, 1.5)
    var current_vol_fog_density := clampf(base_vol_fog_density + current_vol_fog_density_boost, 0.0, 1.0)

    # a storm darkens the sky beyond what its cover alone would
    var cloud_mix := clampf(clouds_storminess * 0.8, 0.0, 1.0)
    var final_cloud_density := _get_final_cloud_density()
    var sky_overcast := clampf(maxf(final_cloud_density, cloud_mix), 0.0, 1.0)
    var overcast_cooling := clampf(sky_overcast * 0.78, 0.0, 1.0)

    _set_shader_param("cloud_flash", current_lightning_flash)
    _set_shader_param("cloud_opacity", lerpf(clouds_opacity, maxf(clouds_opacity, 0.95), clampf(sky_overcast * 0.85, 0.0, 1.0)))
    _set_shader_param("cloud_shadow_color", clouds_color_shadow)
    _set_shader_param("cloud_light_color", clouds_color_light.lerp(Color(0.66, 0.7, 0.78, 1.0), clampf(sky_overcast * 0.35, 0.0, 1.0)))
    _set_shader_param("sun_cloud_occlusion", clampf(clouds_sun_occlusion + sky_overcast * 0.42, 0.0, 0.98))
    _set_shader_param("sky_energy", maxf(0.02, shader_sky_energy * (1.0 - sky_overcast * 0.46) + current_lightning_flash * storm_flash_sky_energy))
    _set_shader_param("night_sky_energy", maxf(0.02, shader_night_sky_energy * (1.0 - sky_overcast * 0.34) + current_lightning_flash * storm_flash_night_sky_energy))
    # Stars are dimmed by the cloud coverage as a whole too, haze and thin cloud included, which the
    # cloud layers alone don't occlude.
    _set_shader_param("stars_energy", maxf(0.0, shader_stars_energy * (1.0 - sky_overcast * 0.98)))
    _set_shader_param("moon_color", moon_color.lerp(Color(0.045, 0.05, 0.06, 1.0), cloud_mix * 0.96))
    _set_shader_param("moon_size", lerpf(moon_size, moon_size * 0.72, cloud_mix * 0.85))
    _set_shader_param("moon_glow_strength", maxf(0.0, moon_glow_strength * (1.0 - cloud_mix * 0.96)))

    if light:
        # the shadows on the ground take their share of the light where the clouds are
        var ground_shadows := clouds_ground_shadow_strength if _cloud_shadows_effect else 0.0
        light.light_energy *= 1.0 - sky_overcast * clouds_light_occlusion * (1.0 - ground_shadows)
        light.light_energy += current_lightning_flash * lerpf(storm_flash_light_energy_clear, storm_flash_light_energy_overcast, sky_overcast)
        light.light_color = light.light_color.lerp(Color(0.58, 0.62, 0.68, 1.0), overcast_cooling * 0.94)
        light.light_color = light.light_color.lerp(storm_flash_light_color, current_lightning_flash * 0.8)

    if env == null:
        return

    var overcast_ambient_color := OVERCAST_AMBIENT_COLOR * minf(
        1.0, env.ambient_light_color.get_luminance() / OVERCAST_AMBIENT_COLOR.get_luminance())
    overcast_ambient_color.a = 1.0
    env.ambient_light_color = env.ambient_light_color.lerp(overcast_ambient_color, overcast_cooling * 0.82)
    env.ambient_light_energy *= maxf(0.18, 1.0 - (sky_overcast * 0.24))

    env.fog_density = current_fog_density
    env.fog_sky_affect = lerpf(env.fog_sky_affect, 1.0, fog_sky_affect_intensity * fog_density_boost)

    env.volumetric_fog_sky_affect = lerpf(env.volumetric_fog_sky_affect, 1.0, vol_fog_sky_affect_intensity * fog_density_boost)
    # A denser fog is computed over a shorter volume in front of the camera, and what that volume
    # lets through depends on density times length: left alone it thickens up to a boost of about
    # 0.6 and thins out again above it, pulsing against the depth fog, which only grows. Past that
    # peak the density makes up for the shortening, so the fog holds what it reached; below the
    # peak nothing changes.
    var vol_fog_boost_per_meter := maxf(vol_fog_density_boost * vol_fog_boost_distance_scale, 0.000001)
    var peak_boost := clampf(
        (vol_fog_boost_per_meter - VOL_FOG_LENGTH_SHRINK * base_vol_fog_density)
        / (2.0 * VOL_FOG_LENGTH_SHRINK * vol_fog_boost_per_meter),
        0.0, 1.0
    )
    var held_boost := minf(fog_density_boost, peak_boost)
    var full_vol_fog_length := env.volumetric_fog_length
    var vol_fog_optical_depth := (
        (base_vol_fog_density + vol_fog_boost_per_meter * held_boost)
        * full_vol_fog_length * (1.0 - VOL_FOG_LENGTH_SHRINK * held_boost)
    )
    env.volumetric_fog_length = maxf(2.0, full_vol_fog_length * (1.0 - VOL_FOG_LENGTH_SHRINK * fog_density_boost))
    env.volumetric_fog_density = vol_fog_optical_depth / env.volumetric_fog_length

    var base_emission := Color(0, 0, 0)
    var volumetric_emission := base_emission * current_storm_fog_emission_scale
    if current_lightning_flash > 0.0:
        volumetric_emission = volumetric_emission.lerp(storm_flash_volumetric_color * (current_lightning_flash * 0.55), current_lightning_flash * storm_flash_volumetric_blend)
    env.volumetric_fog_emission = volumetric_emission

    if current_lightning_flash > 0.0:
        env.ambient_light_color = env.ambient_light_color.lerp(storm_flash_ambient_color, current_lightning_flash * storm_flash_ambient_blend)
        env.ambient_light_energy += current_lightning_flash * (storm_flash_ambient_energy_base + sky_overcast * storm_flash_ambient_energy_overcast_boost)
        env.fog_light_color = env.fog_light_color.lerp(storm_flash_fog_color, current_lightning_flash * 0.7)
        env.volumetric_fog_albedo = env.volumetric_fog_albedo.lerp(storm_flash_volumetric_color, current_lightning_flash * storm_flash_volumetric_blend)

    # The fog the sky takes towards the horizon (fog_sky_horizon_curve) in the colour Godot fogs
    # it with (sky.cpp: the fog light colour in linear times its energy)
    var horizon_fog_color := env.fog_light_color.srgb_to_linear() * env.fog_light_energy
    _set_shader_param("horizon_fog_color", Vector3(horizon_fog_color.r, horizon_fog_color.g, horizon_fog_color.b))
    _set_shader_param("horizon_fog_curve", fog_sky_horizon_curve if env.fog_enabled else 0.0)
    _set_shader_param("horizon_fog_sky_affect", env.fog_sky_affect)
    _set_shader_param("horizon_fog_density", clampf(env.fog_density, 0.0, 1.0))


func _get_all_compositors() -> Array[Compositor]:
    var compositors: Array[Compositor] = []

    var we := _get_world_environment()
    if we and "compositor" in we and we.compositor:
        compositors.append(we.compositor)

    if Engine.is_editor_hint():
        var editor_camera = _get_editor_access().get_editor_camera_3d(0) if _get_editor_access() != null else null
        if editor_camera and "compositor" in editor_camera and editor_camera.compositor:
            if not compositors.has(editor_camera.compositor):
                compositors.append(editor_camera.compositor)

    var vp := get_viewport()
    if vp:
        var cam := vp.get_camera_3d()
        if cam and "compositor" in cam and cam.compositor:
            if not compositors.has(cam.compositor):
                compositors.append(cam.compositor)

    var camera := _find_active_camera()
    if camera and "compositor" in camera and camera.compositor:
        if not compositors.has(camera.compositor):
            compositors.append(camera.compositor)

    return compositors

func _install_sunshafts_compositor_effect() -> void:
    _remove_sunshafts_compositor_effect()

    # Exported setters also run during _ready's settings import, before the targets are bound.
    if not sunshafts_enabled or not _is_ready:
        return

    var compositor := _get_or_create_compositor()
    if not compositor:
        return

    _compositor_effect = SUN_SHAFTS_EFFECT_SCRIPT.new()
    var effects = compositor.compositor_effects
    effects.insert(0, _compositor_effect)
    compositor.compositor_effects = effects
    _success("Installed sunshafts compositor effect")


## The compositor the effects go into, made where there is none, or a local copy of a saved one
func _get_or_create_compositor() -> Compositor:
    var compositor := _get_compositor()
    if not compositor:
        var has_target := false
        if _get_world_environment():
            has_target = true
        elif Engine.is_editor_hint():
            var editor_camera = _get_editor_access().get_editor_camera_3d(0) if _get_editor_access() != null else null
            if editor_camera:
                has_target = true
        else:
            var vp := get_viewport()
            if vp and vp.get_camera_3d(): has_target = true
            elif _find_active_camera(): has_target = true

        if has_target:
            compositor = Compositor.new()
            _set_compositor(compositor)
        else:
            return null

    if not compositor.resource_path.is_empty():
        compositor = compositor.duplicate(true) as Compositor
        _set_compositor(compositor)
    return compositor


func _remove_sunshafts_compositor_effect() -> void:
    _remove_compositor_effects(SUN_SHAFTS_EFFECT_SCRIPT)
    _compositor_effect = null


func _remove_compositor_effects(script: Script) -> void:
    for comp in _get_all_compositors():
        var effects = comp.compositor_effects
        var changed = false
        var i := effects.size() - 1
        while i >= 0:
            if effects[i] != null and effects[i].get_script() == script:
                effects.remove_at(i)
                changed = true
            i -= 1
        if changed:
            comp.compositor_effects = effects


func _update_cloud_shadows_effect() -> void:
    # Exported setters also run during _ready's settings import, before the targets are bound.
    if not clouds_ground_shadows or not _is_ready:
        if _cloud_shadows_effect:
            _remove_cloud_shadows_effect()
        return
    if _cloud_shadows_effect:
        return
    var compositor := _get_or_create_compositor()
    if not compositor:
        return
    _cloud_shadows_effect = CLOUD_SHADOWS_EFFECT_SCRIPT.new()
    var effects = compositor.compositor_effects
    effects.append(_cloud_shadows_effect)
    compositor.compositor_effects = effects
    _process_cloud_shadows()


func _remove_cloud_shadows_effect() -> void:
    _remove_compositor_effects(CLOUD_SHADOWS_EFFECT_SCRIPT)
    _cloud_shadows_effect = null


## The clouds stay over the ground as the camera moves
func _process_cloud_origin() -> void:
    if not _sky_material:
        return
    var camera := _find_active_camera()
    if not camera:
        return
    var origin := Vector2(camera.global_position.x, camera.global_position.z) / 1000.0
    if origin.distance_squared_to(_cloud_origin_km) > 0.0005 * 0.0005:
        _cloud_origin_km = origin
        _set_shader_param("cloud_origin_km", origin)


func _process_cloud_shadows() -> void:
    if not _cloud_shadows_effect or not _sky_material:
        return
    var types := _get_cloud_types()
    _cloud_shadows_effect.amounts = Vector4(types.x, types.y, clouds_storminess, clouds_cumulus_scale)
    _cloud_shadows_effect.layers = Vector4(
        clouds_cumulus_altitude, clouds_stratus_altitude, clouds_softness, clouds_absorption)
    _cloud_shadows_effect.wind_offset = _cloud_wind_offset
    var strength := 0.0
    if _light:
        var sun_direction := _light.global_transform.basis.z.normalized()
        _cloud_shadows_effect.sun_direction = sun_direction
        # the moon's shadows are too faint to bother with
        strength = clouds_ground_shadow_strength * clampf(sun_direction.y * 10.0, 0.0, 1.0)
    _cloud_shadows_effect.strength = strength
    _cloud_shadows_effect.debug_world_position = clouds_ground_shadow_debug

func _update_effect() -> void:
    if not sunshafts_enabled:
        if _compositor_effect:
            _remove_sunshafts_compositor_effect()
        return

    if not _compositor_effect:
        _install_sunshafts_compositor_effect()

    if not _compositor_effect:
        return

    _viewport_size = _get_active_viewport_size()
    _camera = _find_active_camera()
    _light = _get_directional_light()

    var current_base_color = sunshafts_moon_color.lerp(sunshafts_shaft_color, _day_blend)

    var cloud_occlusion := clampf(_get_final_cloud_density() * sunshafts_cloud_occlusion, 0.0, 0.96)
    # only the exposure follows the cloud cover fully - dimming the density and the weight by the
    # same factor as well made the shafts vanish far too quickly
    var shafts_visibility := pow(1.0 - cloud_occlusion, sunshafts_cloud_falloff)
    var shafts_softness := sqrt(shafts_visibility)

    _compositor_effect.set("shaft_color", current_base_color.lerp(Color(0.72, 0.74, 0.78, 1.0), cloud_occlusion * 0.5))
    _compositor_effect.set("density", sunshafts_density * shafts_softness * lerpf(0.7, 1.0, _day_blend))
    _compositor_effect.set("bright_threshold", sunshafts_bright_threshold)
    _compositor_effect.set("weight", sunshafts_weight * shafts_softness * lerpf(1.5, 1.0, _day_blend))
    _compositor_effect.set("decay", sunshafts_decay)
    _compositor_effect.set("exposure", sunshafts_exposure * sunshafts_intensity * shafts_visibility * lerpf(1.3, 1.0, _day_blend))
    _compositor_effect.set("max_radius", sunshafts_max_radius)
    _compositor_effect.set("sample_count", sunshafts_perf_sample_count)
    _compositor_effect.set("dither_strength", sunshafts_perf_dither_strength)

func _process_sunshafts() -> void:
    if not _compositor_effect:
        return
    var visible: bool = false
    if _camera and _light and _viewport_size.x > 0.0 and _viewport_size.y > 0.0:
        var sun_dir: Vector3 = _light.global_transform.basis.z.normalized()
        var sun_world_pos: Vector3 = _camera.global_position + sun_dir * sunshafts_distance
        if not _camera.is_position_behind(sun_world_pos):
            var sun_uv: Vector2 = _camera.unproject_position(sun_world_pos) / _viewport_size
            visible = sun_uv.is_finite()
            _compositor_effect.sun_screen_uv = sun_uv
    _compositor_effect.sun_visible = visible

func _find_active_camera() -> Camera3D:
    if not is_inside_tree(): return null
    if Engine.is_editor_hint():
        var editor_access = _get_editor_access()
        if editor_access != null:
            return editor_access.get_editor_camera_3d(0)
    var vp = get_viewport()
    return vp.get_camera_3d() if vp else null

func _get_active_viewport_size() -> Vector2:
    if not is_inside_tree(): return Vector2.ZERO
    if Engine.is_editor_hint():
        var editor_access = _get_editor_access()
        if editor_access != null:
            return editor_access.get_editor_viewport_size(0)
    var vp = get_viewport()
    return vp.get_visible_rect().size if vp else Vector2.ZERO


func get_day_blend() -> float:
    return _day_blend
