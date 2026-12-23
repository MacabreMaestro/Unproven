shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled, blend_mix, depth_draw_always, cull_back;
// Only depth: the vehicle in the vehicle editor's overlay, so that what is drawn there is hidden
// behind parts. Nothing of it is seen.

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
