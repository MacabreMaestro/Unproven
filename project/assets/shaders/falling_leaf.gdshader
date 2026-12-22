shader_type spatial;
render_mode cull_disabled, shadows_disabled;
// One falling leaf, or flake of snow blown off a tree (falling_leaves.gdshader): a leaf's outline on
// a small square, lit from both sides, in the colour and with the fade the particle gives it.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/tree_common.gdshaderinc"

varying float snow;

void vertex() {
	snow = INSTANCE_CUSTOM.w;
}

void fragment() {
	vec2 at = UV * 2.0 - 1.0;
	// A leaf: pointed at both ends; snow: round.
	float edge = snow > 0.5 ? length(at) : length(vec2(at.x * (1.6 + 0.9 * abs(at.y)), at.y));
	if (edge > 1.0 || screen_pattern(FRAGCOORD.xy) >= COLOR.a) {
		discard;
	}
	ALBEDO = COLOR.rgb;
	BACKLIGHT = COLOR.rgb * 0.5;
	EMISSION = COLOR.rgb * sky_through_leaves();
	ROUGHNESS = 0.8;
	SPECULAR = 0.1;
	FOG = world_haze_at((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
}
