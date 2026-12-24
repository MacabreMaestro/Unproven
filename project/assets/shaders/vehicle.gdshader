shader_type spatial;
// Vehicles in the world, in the colours of their corners, with the same air and water in front of
// them as everything else. In the vehicle editor also with its grid and faded bodies.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/vehicle_editing.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	editing_at = VERTEX / cell;
	editing_normal = NORMAL;
	editing_body = UV2.x;
	editing_grid = UV2.y;
}

void fragment() {
	ALBEDO = editing_color(pow(COLOR.rgb, vec3(2.2)) * 0.68);
	ROUGHNESS = 0.8;
	SPECULAR = 0.15;
	FOG = world_haze_at(world_pos);
}
