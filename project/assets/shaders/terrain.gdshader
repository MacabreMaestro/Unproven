shader_type spatial;
// Terrain: blends grass / sand / rock by the per-vertex weights the C++ mesh builder writes
// into COLOR (r rock = steep slopes, g sand = shorelines, b grass), with world-space noise
// for variation so no texture assets are needed.

uniform vec3 grass_color : source_color = vec3(0.17, 0.27, 0.11);
uniform vec3 grass_dry_color : source_color = vec3(0.33, 0.33, 0.16);
uniform vec3 sand_color : source_color = vec3(0.62, 0.56, 0.42);
uniform vec3 rock_color : source_color = vec3(0.34, 0.33, 0.32);
uniform vec3 rock_dark_color : source_color = vec3(0.2, 0.2, 0.21);
uniform sampler2D detail_noise : filter_linear_mipmap_anisotropic, repeat_enable;
// 0 = dry, 1 = soaked (darker, glossier while it rains).
uniform float wetness : hint_range(0.0, 1.0) = 0.0;

varying vec3 world_pos;
varying vec4 weights;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	weights = COLOR;
}

void fragment() {
	float large = texture(detail_noise, world_pos.xz * 0.012).r;
	float fine = texture(detail_noise, world_pos.xz * 0.21).r;
	float micro = texture(detail_noise, world_pos.xz * 1.37).r;   // close-up detail
	fine = mix(fine, micro, 0.45);
	vec3 grass = mix(grass_color, grass_dry_color, smoothstep(0.35, 0.75, large)) * (0.8 + 0.4 * fine);
	vec3 rock = mix(rock_dark_color, rock_color, fine) * (0.9 + 0.2 * large);
	vec3 sand = sand_color * (0.9 + 0.15 * fine);
	float total = max(weights.r + weights.g + weights.b, 0.0001);
	vec3 albedo = (rock * weights.r + sand * weights.g + grass * weights.b) / total;
	float roughness = (0.82 * weights.r + 0.9 * weights.g + 0.95 * weights.b) / total;

	ALBEDO = albedo * mix(1.0, 0.6, wetness);
	ROUGHNESS = mix(roughness, 0.35, wetness * 0.8);
	SPECULAR = 0.4;
}
