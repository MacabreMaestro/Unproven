shader_type spatial;
render_mode cull_back;
// The ground. Tiles of several detail levels (src/core/worldgen/terrain_chunk.h) slide into each
// other with distance; every triangle is shaded flat. What the ground is made of comes per vertex:
// CUSTOM1 = rock, desert, arctic, cliff. Beaches and snow caps follow from the height.
// Texture scales are multiples of 1/4096, so moving the scene's origin in 4096 m steps
// (WorldView) never shows.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform float lod_range = 268.8;   // UnpTerrainView.get_base_range()
uniform vec3 grass_color : source_color = vec3(0.2, 0.31, 0.12);
uniform vec3 grass_dry_color : source_color = vec3(0.39, 0.39, 0.18);
uniform vec3 sand_color : source_color = vec3(0.7, 0.62, 0.45);
uniform vec3 seabed_color : source_color = vec3(0.36, 0.38, 0.32);
uniform vec3 desert_color : source_color = vec3(0.76, 0.56, 0.34);
uniform vec3 snow_color : source_color = vec3(0.79, 0.83, 0.88);
uniform vec3 ice_color : source_color = vec3(0.62, 0.71, 0.79);
uniform vec3 rock_color : source_color = vec3(0.4, 0.38, 0.36);
uniform vec3 rock_dark_color : source_color = vec3(0.23, 0.23, 0.24);
uniform vec3 desert_rock_color : source_color = vec3(0.55, 0.36, 0.24);
uniform sampler2D detail_noise : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;   // darker and glossier while it rains

varying vec3 world_pos;     // bent around the planet
varying vec2 flat_at;       // the same place on the flat plane
varying float real_height;  // above the sea
varying vec4 materials;

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;   // tiles are only moved, never turned
	flat_at = corner.xz + VERTEX.xz;
	float range = lod_range * CUSTOM0.y;
	float blend = clamp((detail_distance(flat_at) / range - 0.85) / 0.15, 0.0, 1.0);
	real_height = mix(VERTEX.y, CUSTOM0.x, blend);
	world_pos = bend(flat_at, real_height);
	VERTEX = world_pos - corner;
	NORMAL = vec3(0.0, 1.0, 0.0);
	materials = CUSTOM1;
}

void fragment() {
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = dot(facet, VIEW) < 0.0 ? -facet : facet;
	vec3 world_facet = (INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz;
	// Gentle ground gets a little more relief than it has, so its triangles read as such.
	vec3 upright = up_at(world_pos);
	float up = clamp(dot(world_facet, upright), 0.0, 1.0);
	vec3 aside = world_facet - upright * up;
	float exaggerate = mix(1.9, 1.0, smoothstep(0.02, 0.25, length(aside)));
	NORMAL = normalize((VIEW_MATRIX * vec4(upright * up + aside * exaggerate, 0.0)).xyz);

	// Each pattern fades before it is seen to repeat.
	float away = length(VERTEX);
	float region = mix(texture(detail_noise, flat_at * (1.0 / 4096.0)).r, 0.5, smoothstep(15000.0, 60000.0, away));
	float field = mix(texture(detail_noise, flat_at.yx * (5.0 / 4096.0)).r, region, smoothstep(2000.0, 9000.0, away));
	float large = mix(texture(detail_noise, flat_at * (1.0 / 64.0)).r, 0.5, smoothstep(150.0, 900.0, away));
	float fine = mix(texture(detail_noise, flat_at * (13.0 / 64.0)).r, texture(detail_noise, flat_at * (88.0 / 64.0)).r, 0.45);
	float broad = mix(mix(region, field, 0.5), large, 0.3);

	float desert = materials.g;
	float arctic = materials.b;
	vec3 color = mix(grass_color, grass_dry_color, smoothstep(0.35, 0.7, broad)) * (0.8 + 0.4 * fine);
	color = mix(color, desert_color * (0.88 + 0.12 * broad + 0.12 * fine), desert);
	color = mix(color, mix(snow_color, ice_color, smoothstep(0.55, 0.8, large)) * (0.94 + 0.08 * fine), arctic);
	float roughness = mix(0.95, 0.75, arctic);

	// Beaches, then the sea floor.
	float sand = (1.0 - smoothstep(2.2, 4.2, real_height + 2.5 * (large - 0.5))) * (1.0 - materials.a) * (1.0 - 0.8 * arctic);
	vec3 shore = mix(sand_color, seabed_color, smoothstep(-2.0, -25.0, real_height)) * (0.92 + 0.14 * fine);
	shore *= mix(0.72, 1.0, smoothstep(-0.2, 0.7, real_height));   // wet where the waves reach
	color = mix(color, shore, sand);

	float rock = max(materials.r, 1.0 - smoothstep(0.55, 0.75, up));
	rock *= 1.0 - 0.6 * smoothstep(0.86, 0.97, up) * (1.0 - materials.a);
	vec3 stone = mix(rock_dark_color, mix(rock_color, desert_rock_color, desert), fine) * (0.85 + 0.3 * broad);
	color = mix(color, stone, rock);
	roughness = mix(roughness, 0.85, rock);

	// Snow stays on high ground that isn't too steep, and on arctic rock.
	float snow_line = 900.0 + 500.0 * (region - 0.5) + 4000.0 * desert;
	float snow = max(smoothstep(snow_line, snow_line + 250.0, real_height), arctic * rock) * smoothstep(0.62, 0.8, up);
	color = mix(color, snow_color, snow);

	float wet = wetness * (1.0 - max(arctic, snow));
	ALBEDO = color * mix(1.0, 0.6, wet);
	ROUGHNESS = mix(roughness, 0.4, wet * 0.8);
	SPECULAR = 0.35;
	FOG = world_haze_at(world_pos);
}
