// Parts as the vehicle editor draws them without the world: see vehicle_block.gdshader.

#include "res://assets/shaders/vehicle_editing.gdshaderinc"

uniform vec3 sky : source_color = vec3(0.98, 0.99, 1.0);
uniform vec3 ground : source_color = vec3(0.42, 0.44, 0.52);
uniform vec3 toward_light = vec3(0.42, 0.8, 0.62);
uniform float see_through = 0.25;   // how much is left of it, with SEE_THROUGH
uniform vec3 tint : source_color = vec3(1.0);   // the part pictures: in the paint chosen (parts are white)

varying vec3 way;

void vertex() {
	way = NORMAL;
	editing_at = VERTEX / cell;
	editing_normal = NORMAL;
	editing_body = UV2.x;
	editing_grid = UV2.y;
}

void fragment() {
	vec3 n = normalize(way);
	float light = max(dot(n, normalize(toward_light)), 0.0);
	vec3 color = pow(COLOR.rgb, vec3(2.2)) * tint;
	ALBEDO = editing_color(color * (mix(ground, sky, n.y * 0.5 + 0.5) * 0.55 + light * 0.46));
#ifdef SEE_THROUGH
	ALPHA = see_through;
#endif
}
