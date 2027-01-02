shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, shadows_disabled;
// Power lines. VERTEX: along the wire, NORMAL: the way it runs, UV.x: which edge, -1 or 1. Never thinner than
// about a pixel; further away fewer pixels of it instead.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform float reach = 320.0;
varying vec3 world_pos;
varying float strength;

void vertex() {
	vec3 at = bend(MODEL_MATRIX[3].xz + VERTEX.xz, VERTEX.y);
	float away = distance(at, world_view.xyz);
	float pixel = away * 2.0 / (VIEWPORT_SIZE.y * PROJECTION_MATRIX[1][1]);
	float half_wide = max(0.011, 0.55 * pixel);
	vec3 side = cross(NORMAL, at - world_view.xyz);
	world_pos = at + side / max(length(side), 1e-4) * half_wide * UV.x;
	strength = min(1.0, 0.03 / (2.0 * half_wide) + 0.25) * (1.0 - smoothstep(reach * 0.6, reach, away));
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	if (screen_pattern(FRAGCOORD.xy) >= strength) {
		discard;
	}
	ALBEDO = vec3(0.02);
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
	FOG = world_haze_at(world_pos);
}
