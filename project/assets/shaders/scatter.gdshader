shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Grass tufts, shrubs and stones (src/core/worldgen/scatter.h).
// INSTANCE_CUSTOM: snow, desert, chance, damp: how much of a rainforest it stands in (each 0..1).

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/plant.gdshaderinc"

uniform vec3 color_bottom : source_color = vec3(0.2, 0.27, 0.11);
uniform vec3 color_top : source_color = vec3(0.36, 0.42, 0.19);
uniform vec3 color_dry : source_color = vec3(0.56, 0.5, 0.33);     // plants in a desert
uniform vec3 color_desert : source_color = vec3(0.55, 0.36, 0.24); // stones there
uniform vec3 color_snow : source_color = vec3(0.79, 0.83, 0.88);
uniform vec3 color_frost : source_color = vec3(0.8, 0.86, 0.88);
uniform vec3 color_moss : source_color = vec3(0.27, 0.37, 0.13);
uniform bool stone = false;
uniform float roughness = 0.95;

varying vec3 world_pos;
varying vec3 model_pos;
varying vec3 world_normal;
varying float height;
varying vec4 traits;

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y);
	float keep = plant_size(flat_at);
	height = clamp(UV.y, 0.0, 1.0);
	traits = INSTANCE_CUSTOM;
	model_pos = VERTEX;
	vec3 point = (MODEL_MATRIX * vec4(VERTEX * keep, 0.0)).xyz;
	world_normal = stone ? normalize(mat3(MODEL_MATRIX) * NORMAL) : vec3(0.0, 1.0, 0.0);
	if (!stone) {
		point = plant_bend(point, flat_at, base, height, length(MODEL_MATRIX[1].xyz) * keep, traits.z);
	}
	world_pos = base + point;
	NORMAL = normalize((VIEW_MATRIX * vec4(world_normal, 0.0)).xyz);
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
}

// A thin, wandering line where the noise crosses its middle.
float hairline(vec2 at) {
	float n = texture(noise, at).r - 0.5;
	return 1.0 - smoothstep(0.0, 1.5, abs(n) / max(fwidth(n), 0.004));
}

void fragment() {
	vec3 color = mix(color_bottom, color_top, height);
	float away = length(VERTEX);
	if (stone) {
		vec3 facet = normalize(world_normal);
		NORMAL = normalize((VIEW_MATRIX * vec4(facet, 0.0)).xyz);
		color = mix(color, color_desert * (0.75 + 0.5 * height), traits.y);
		color *= 0.85 + 0.3 * traits.z;
		if (traits.y > 0.5 && traits.z < 0.2 && away < 40.0) {   // one in five is cracked
			vec3 side = abs(facet);
			vec2 at = side.y > 0.6 ? model_pos.xz : (side.x > side.z ? model_pos.zy : model_pos.xy);
			color *= 1.0 - 0.6 * hairline(at * 0.12 + traits.z * 5.0) * (1.0 - smoothstep(15.0, 40.0, away));
		}
		// Moss on top of two in five, where it is neither dry nor frozen.
		float mossy = smoothstep(0.58, 0.68, fract(traits.z * 7.3)) * (1.0 - smoothstep(0.1, 0.4, traits.y)) * (1.0 - smoothstep(0.1, 0.4, traits.x));
		if (mossy > 0.0) {
			float patches = away < 60.0 ? texture(noise, model_pos.xz * 0.35 + traits.z * 3.0).r : 0.5;
			color = mix(color, color_moss * (0.75 + 0.5 * patches), mossy * smoothstep(0.5, 0.68, facet.y + 0.5 * (patches - 0.5)) * smoothstep(0.3, 0.55, height));
		}
		color = mix(color, color_snow, smoothstep(0.35, 0.6, traits.x) * smoothstep(0.45, 0.62, facet.y));
	} else {
		NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		color = mix(grass_in_season(color, traits.z), color, max(traits.y, traits.x));   // not in deserts or the cold
		color = mix(color, color_dry * (0.5 + 0.5 * height), traits.y * 0.6);
		color = mix(color, vec3(dot(color, vec3(0.3, 0.6, 0.1))) * 1.15, traits.y * 0.4);   // bleached by the sun
		color = mix(color, color_frost, traits.x * (0.25 + 0.4 * height));                   // frosted
		color = mix(color, mix(vec3(0.04, 0.065, 0.008), vec3(0.095, 0.155, 0.014), height), 0.92 * traits.w);   // deep green in rainforest
		color *= 0.88 + 0.24 * traits.z;
		color *= mix(0.8, 1.0, height);   // less light reaches down between the leaves
	}
	// At night, with no sun to outline them, plants catch as much of the sky as the ground around them.
	EMISSION = stone ? vec3(0.0) : color * (world_zenith_color + world_horizon_color) * 0.16;
	ALBEDO = color;
	ROUGHNESS = roughness;
	SPECULAR = 0.2;
	FOG = world_haze_at(world_pos);
}
