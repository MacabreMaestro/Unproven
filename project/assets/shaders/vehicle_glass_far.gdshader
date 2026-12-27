shader_type spatial;
// The windows of vehicles far away (vehicle.gd): opaque, dark and shiny, which is what glass looks
// like from there, at the cost of a block's face.

#include "res://assets/shaders/world_common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * 0.1;
	ROUGHNESS = 0.08;
	SPECULAR = 0.8;
	FOG = world_haze_at(world_pos);
}
