shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
// Glass in the vehicle editor (EditorStage): see-through, tinted by its paint, paler and less clear
// the more slanted it is seen, with no lights, as the editor draws everything.

void fragment() {
	vec3 tint = pow(COLOR.rgb, vec3(2.2));
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = pow(1.0 - facing, 3.0);
	ALBEDO = mix(tint * 0.7, vec3(0.92, 0.96, 1.0), 0.2 + 0.6 * fresnel);
	ALPHA = 0.2 + 0.55 * fresnel;
}
