shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
// A mirror plane of the vehicle editor: see-through, in the colour of its axis, with a faint grid
// on the borders of the cells (stronger every metre). The quad's own x and y are along the plane;
// `shift` moves them to the cells of the vehicle.

uniform vec4 color : source_color = vec4(1.0, 0.3, 0.3, 0.13);
uniform vec2 shift = vec2(0.0);
uniform float cell = 0.2;

varying vec2 at;

void vertex() {
	at = (VERTEX.xy + shift) / cell;
}

void fragment() {
	vec2 near = abs(fract(at + 0.5) - 0.5) / max(fwidth(at), vec2(1e-4));
	float line = 1.0 - smoothstep(0.3, 1.2, min(near.x, near.y));
	vec2 metre = abs(fract(at / 5.0 + 0.5) - 0.5) * 5.0 / max(fwidth(at), vec2(1e-4));
	float strong = 1.0 - smoothstep(0.4, 1.4, min(metre.x, metre.y));
	ALBEDO = color.rgb;
	ALPHA = clamp(color.a + line * 0.12 + strong * 0.14, 0.0, 1.0);
}
