// The marks of a dial or a knob (PartVisuals): flat, on a square laid on its face, drawn so they stay
// sharp from near and far. UV is the place on the part's face in cells, its middle at (0.5, 0.5); the
// marks go round it from -sweep to +sweep, 0 toward -z (UV -y). See control_marks.gdshader and
// control_marks_flat.gdshader (the vehicle editor's).

uniform int mark_count = 11;
uniform int mark_long_every = 5;            // every so many is longer, from the first
uniform float mark_sweep = 2.35619;         // radians either way
uniform float mark_outer = 0.36;            // cells from the middle
uniform float mark_long = 0.07;
uniform float mark_short = 0.04;
uniform float mark_half_width = 0.016;
uniform vec3 mark_color = vec3(0.04);

// 1 on a mark, 0 beside it, soft over a pixel.
float mark_shown(vec2 uv) {
	vec2 p = uv - vec2(0.5);
	float r = length(p);
	float a = atan(p.x, -p.y);
	float steps = float(max(mark_count - 1, 1));
	float i = clamp(round((a + mark_sweep) / (2.0 * mark_sweep) * steps), 0.0, steps);
	float off = a - mix(-mark_sweep, mark_sweep, i / steps);
	float along = r * cos(off);
	float across = abs(r * sin(off));
	float length_of = int(i) % max(mark_long_every, 1) == 0 ? mark_long : mark_short;
	float w = max(fwidth(r), 1e-5) * 0.75;
	return (1.0 - smoothstep(mark_half_width - w, mark_half_width + w, across))
			* smoothstep(mark_outer - length_of - w, mark_outer - length_of + w, along)
			* (1.0 - smoothstep(mark_outer - w, mark_outer + w, along));
}
