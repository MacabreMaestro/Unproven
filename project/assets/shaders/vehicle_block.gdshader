shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled;
// Parts in the vehicle editor and in its pictures: flat faces in the colours of their corners, no
// lights or shadows. How bright a face is goes by the way it looks, so every edge shows.

uniform vec3 sky : source_color = vec3(0.98, 0.99, 1.0);
uniform vec3 ground : source_color = vec3(0.42, 0.44, 0.52);
uniform vec3 toward_light = vec3(0.42, 0.8, 0.62);

varying vec3 way;

void vertex() {
	way = NORMAL;
}

void fragment() {
	vec3 n = normalize(way);
	float light = max(dot(n, normalize(toward_light)), 0.0);
	vec3 color = pow(COLOR.rgb, vec3(2.2));
	ALBEDO = color * (mix(ground, sky, n.y * 0.5 + 0.5) * 0.55 + light * 0.46);
}
