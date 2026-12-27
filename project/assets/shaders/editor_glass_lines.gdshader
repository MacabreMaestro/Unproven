shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;
// The outlines of glass parts in the vehicle editor (EditorStage.set_glass_lines()): light blue,
// a little nearer the eye than the faces they lie on, so that they are drawn over them.

uniform vec4 color : source_color = vec4(0.35, 0.68, 1.0, 0.9);

void vertex() {
	VERTEX = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz * 0.997;
}

void fragment() {
	ALBEDO = color.rgb;
	ALPHA = color.a;
}
