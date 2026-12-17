shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Grass tufts, shrubs and stones (src/core/worldgen/scatter.h): they sway in the wind, bend with
// the world, and shrink away just before the object view distance so none pops in or out.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 color_bottom : source_color = vec3(0.14, 0.2, 0.08);
uniform vec3 color_top : source_color = vec3(0.36, 0.42, 0.19);
uniform float sway = 1.0;        // how far the top moves
uniform float fade_distance = 400.0;
uniform float roughness = 0.95;
uniform bool lit_from_above = true;   // plants: soft light instead of hard facets
uniform vec2 wind = vec2(1.0, 0.3);   // m/s

varying vec3 world_pos;
varying float shade;

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	float flat_distance = length(base.xz - world_view.xz);
	float keep = 1.0 - smoothstep(0.8, 1.0, flat_distance / fade_distance);
	shade = clamp(UV.y, 0.0, 1.0);
	float speed = length(wind);
	float phase = TIME * (1.2 + speed * 0.12) + dot(base.xz, vec2(0.31, 0.23));
	vec2 lean = wind * 0.012 + normalize(wind + vec2(0.001)) * sin(phase) * (0.04 + speed * 0.006);
	vec3 position = base + (MODEL_MATRIX * vec4(VERTEX * keep, 0.0)).xyz;
	position.xz += lean * sway * UV.y * UV.y * keep;
	position.y -= curvature_drop(flat_distance);
	world_pos = position;
	vec3 normal = lit_from_above ? vec3(0.0, 1.0, 0.0) : normalize(mat3(MODEL_MATRIX) * NORMAL);
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	VERTEX = (VIEW_MATRIX * vec4(position, 1.0)).xyz;
}

void fragment() {
	if (lit_from_above) {
		NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	}
	ALBEDO = mix(color_bottom, color_top, shade);
	ROUGHNESS = roughness;
	SPECULAR = 0.2;
	FOG = world_haze_at(world_pos);
}
