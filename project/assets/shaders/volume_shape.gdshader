shader_type spatial;
// A closed space in the editor's volume tool: tinted, seen through the see-through vehicle from any
// side (drawn after it, without the depth test), and a little darker where it turns away from the
// camera so that its shape can be told.
render_mode unshaded, shadows_disabled, fog_disabled, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled;

uniform vec4 color : source_color = vec4(1.0);

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	ALBEDO = color.rgb * (0.55 + 0.45 * facing);
	ALPHA = color.a * (0.75 + 0.25 * (1.0 - facing));
}
