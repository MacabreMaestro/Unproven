shader_type spatial;
render_mode cull_disabled;
// The marks of a dial or a knob in the world: see control_marks.gdshaderinc.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/control_marks.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = pow(mark_color, vec3(2.2)) * 0.68;
	ROUGHNESS = 0.8;
	SPECULAR = 0.15;
	ALPHA = mark_shown(UV);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	FOG = world_haze_at(world_pos);
}
