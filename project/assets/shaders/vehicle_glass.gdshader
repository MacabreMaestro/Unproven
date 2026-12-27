shader_type spatial;
render_mode blend_premul_alpha, depth_draw_never, cull_back, specular_schlick_ggx;
// The windows of vehicles in the world, near (vehicle.gd): clear glass, tinted by its paint, which
// mirrors the sky and lights the more slanted it is seen (Fresnel). Premultiplied, so what it mirrors
// isn't dimmed by how clear it is. Far away vehicle_glass_far.gdshader takes its place.

#include "res://assets/shaders/world_common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 tint = pow(COLOR.rgb, vec3(2.2));
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = 0.04 + 0.96 * pow(1.0 - facing, 5.0);
	float alpha = mix(0.12, 0.9, fresnel);
	ALBEDO = tint * 0.35 * alpha;
	ALPHA = alpha;
	ROUGHNESS = 0.03;
	METALLIC = 0.0;
	SPECULAR = 0.9;
	FOG = world_haze_at(world_pos);
}
