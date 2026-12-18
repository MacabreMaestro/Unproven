shader_type spatial;
// Icebergs (IcebergField): coloured by their corners, with the same air and water in front of them
// as everything else.

#include "res://assets/shaders/world_common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.4;
	SPECULAR = 0.4;
	RIM = 0.3;
	FOG = world_haze_at(world_pos);
}
