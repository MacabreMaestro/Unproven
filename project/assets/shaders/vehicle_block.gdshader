shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled;
// Blocks in the vehicle editor: plain and quick, no lights or shadows. Light from above and one
// side by the way a face looks, and a soft bevel along the edges so single blocks can be told
// apart; from afar, where it would flicker, the bevel fades.

uniform vec3 color : source_color = vec3(0.72, 0.75, 0.8);
uniform vec3 sky : source_color = vec3(0.93, 0.96, 1.0);
uniform vec3 ground : source_color = vec3(0.42, 0.44, 0.52);
uniform vec3 toward_light = vec3(0.45, 0.8, 0.4);
uniform float grid = 0.2;

varying vec3 at;       // in the block, -1..1
varying vec3 way;

void vertex() {
	at = VERTEX / (grid * 0.5);
	way = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec3 face = step(0.5, abs(way));
	vec3 side = at * (1.0 - face);
	vec3 pixel = fwidth(at);
	float near = 1.0 - smoothstep(0.08, 0.5, max(pixel.x, max(pixel.y, pixel.z)));
	vec3 rounding = sign(side) * smoothstep(vec3(0.84), vec3(1.0), abs(side)) * near;
	vec3 n = normalize(way + rounding * 0.75);
	float light = max(dot(n, normalize(toward_light)), 0.0);
	float edge = max(abs(side.x), max(abs(side.y), abs(side.z)));
	float line = smoothstep(0.95, 0.995, edge) * near;
	ALBEDO = color * (mix(ground, sky, n.y * 0.5 + 0.5) * 0.62 + light * 0.5) * (1.0 - 0.28 * line);
}
