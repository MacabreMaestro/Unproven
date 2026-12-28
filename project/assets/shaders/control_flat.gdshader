shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled;
// What logic parts show besides their shape, as the vehicle editor and its part pictures draw them:
// lit by the way each face looks, without lights, as vehicle_block.gdshader draws the parts. What
// UV2.x marks (1) shows `glow_color`, `glow` of the way (see control_glow.gdshader).

instance uniform float glow = 0.0;
instance uniform vec3 glow_color = vec3(0.0);
// The part's own colours (ControlLook.show_colors()), which what UV2.y marks (1, 2) is drawn in.
instance uniform vec3 paint_1 = vec3(1.0);   // linear
instance uniform vec3 paint_2 = vec3(1.0);   // linear
uniform vec3 sky : source_color = vec3(0.98, 0.99, 1.0);
uniform vec3 ground : source_color = vec3(0.42, 0.44, 0.52);
uniform vec3 toward_light = vec3(0.42, 0.8, 0.62);

varying vec3 way;
varying float glows;
varying float slot;

// The colour of a corner: its own, or white tinted by the part's colour it takes.
vec3 painted(vec3 color) {
	return color * (slot > 1.5 ? paint_2 : slot > 0.5 ? paint_1 : vec3(1.0));
}

void vertex() {
	way = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	glows = UV2.x;
	slot = UV2.y;
}

void fragment() {
	vec3 n = normalize(way);
	float light = max(dot(n, normalize(toward_light)), 0.0);
	float lit = clamp(glow, 0.0, 1.0) * glows;
	vec3 color = painted(pow(COLOR.rgb, vec3(2.2))) * (1.0 - 0.85 * lit);
	ALBEDO = color * (mix(ground, sky, n.y * 0.5 + 0.5) * 0.55 + light * 0.46) + glow_color * lit;
}
