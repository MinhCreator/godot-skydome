shader_type sky;
// The clouds are drawn at half the resolution (Skydome.clouds_half_resolution), the rest of the
// sky in full
render_mode use_half_res_pass;

#define CLOUDS_HALF_RES
#include "res://addons/gnd_skydome/filmic_procedural_sky.gdshaderinc"
