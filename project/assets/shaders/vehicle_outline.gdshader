shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled, cull_disabled, depth_draw_never;
// The edges of one block in the vehicle editor: where the next one goes, or (red) the one about to
// be deleted.

uniform vec4 color : source_color = vec4(1.0);
uniform float fill = 0.15;
uniform float half_side = 0.1;

varying vec3 at;
varying vec3 way;

void vertex() {
	at = VERTEX / half_side;
	way = abs(NORMAL);
}

void fragment() {
	vec3 side = abs(at) * (1.0 - step(0.5, way));
	float edge = max(side.x, max(side.y, side.z));
	float wide = max(0.07, fwidth(edge) * 2.0);   // at least two pixels
	ALBEDO = color.rgb;
	ALPHA = color.a * max(fill, smoothstep(1.0 - wide, 1.0 - wide * 0.6, edge));
}
