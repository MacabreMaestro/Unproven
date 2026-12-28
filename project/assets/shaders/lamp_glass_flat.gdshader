shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled, blend_mix, depth_draw_opaque, cull_back;
// lamp_glass.gdshader as the vehicle editor and its part pictures draw it: lit by the way each face
// looks, as vehicle_block.gdshader draws the parts, see-through as much as the corners' alpha says.

instance uniform float glow = 0.0;
instance uniform vec3 glow_color = vec3(0.0);   // linear
uniform vec3 sky : source_color = vec3(0.98, 0.99, 1.0);
uniform vec3 ground : source_color = vec3(0.42, 0.44, 0.52);
uniform vec3 toward_light = vec3(0.42, 0.8, 0.62);

varying vec3 way;
varying float glows;

void vertex() {
	way = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	glows = UV.x;
}

void fragment() {
	vec3 n = normalize(way);
	float light = max(dot(n, normalize(toward_light)), 0.0);
	float lit = clamp(glow, 0.0, 1.0) * glows;
	vec3 color = pow(COLOR.rgb, vec3(2.2)) * (1.0 - 0.85 * lit);
	ALBEDO = color * (mix(ground, sky, n.y * 0.5 + 0.5) * 0.55 + light * 0.46) + glow_color * lit;
	ALPHA = mix(COLOR.a, 0.94, lit);
}
