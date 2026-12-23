shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled, blend_mix, depth_draw_always, cull_back;
// The same as vehicle_block.gdshader, but one can see through it: while the logic tool is used.

#define SEE_THROUGH
#include "res://assets/shaders/vehicle_block.gdshaderinc"
