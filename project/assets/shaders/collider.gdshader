shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled;
// The collider view (F3): what physics sees, in flat colours. On the ground's tiles it is the
// ground itself (the same triangles as its collision); on blocks and the character a colour per
// kind. Unshaded, lit only by a fixed light from the sun's side: no shadows, no fog, no textures.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 color : source_color = vec3(0.45, 0.5, 0.42);
uniform bool ground = false;   // the ground's tiles: bent and blended like terrain.gdshader
uniform float lod_range = 268.8;

void vertex() {
	if (ground) {
		vec3 corner = MODEL_MATRIX[3].xyz;
		vec2 flat_at = corner.xz + VERTEX.xz;
		float blend = clamp((detail_distance(flat_at) / (lod_range * CUSTOM0.y) - 0.85) / 0.15, 0.0, 1.0);
		VERTEX = bend(flat_at, mix(VERTEX.y, CUSTOM0.x, blend)) - corner;
	}
}

void fragment() {
	vec3 normal = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	vec3 sun = normalize((VIEW_MATRIX * vec4(world_sun_direction, 0.0)).xyz);
	float light = 0.5 + 0.5 * max(dot(normal, sun), 0.0);
	ALBEDO = color * light;
}
