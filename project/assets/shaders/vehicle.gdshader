shader_type spatial;
// Vehicles in the world, in the colours of their corners, with the same air and water in front of
// them as everything else.

#include "res://assets/shaders/world_common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * 0.68;
	ROUGHNESS = 0.55;
	SPECULAR = 0.4;
	FOG = world_haze_at(world_pos);
}
