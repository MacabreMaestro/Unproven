shader_type spatial;
// Icebergs (IcebergField): coloured by their corners, with the same air and water in front of them
// as everything else.

#include "res://assets/shaders/world_common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	// They rise out of the sea with distance, so none appears all at once (IcebergField.REACH).
	float there = 1.0 - smoothstep(17000.0, 21500.0, distance(MODEL_MATRIX[3].xyz, world_view.xyz));
	VERTEX *= there;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	AO = sky_share((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz, up_at(world_pos));
	ROUGHNESS = 0.4;
	SPECULAR = 0.4;
	RIM = 0.3;
	FOG = world_haze_at(world_pos);
}
