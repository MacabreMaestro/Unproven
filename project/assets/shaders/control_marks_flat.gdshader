shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled, cull_disabled;
// The marks of a dial or a knob as the vehicle editor draws them, without lights (as
// vehicle_block.gdshader): see control_marks.gdshaderinc.

#include "res://assets/shaders/control_marks.gdshaderinc"

void fragment() {
	ALBEDO = pow(mark_color, vec3(2.2));
	ALPHA = mark_shown(UV);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ALPHA_ANTIALIASING_EDGE = 0.3;
}
