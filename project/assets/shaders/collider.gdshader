shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled;
// The collider view (F3): what physics sees, in flat colours. The ground is dark where nothing
// is solid and light where it is now (the same triangles as its collision); blocks and the
// character have a colour per kind. Unshaded, lit only by a fixed light from the sun's side: no shadows, no fog, no textures.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 color : source_color = vec3(0.45, 0.5, 0.42);
uniform bool ground = false;   // the ground's tiles: bent and blended like terrain.gdshader
uniform float lod_range = 268.8;
uniform vec2 solid[64];        // corners of the squares of ground that are solid now (flat, from the origin)
uniform int solid_count = 0;
uniform float solid_side = 8.0;
uniform vec3 solid_color : source_color = vec3(0.55, 0.72, 0.5);

varying vec2 flat_place;

void vertex() {
	if (ground) {
		vec3 corner = MODEL_MATRIX[3].xyz;
		vec2 flat_at = corner.xz + VERTEX.xz;
		flat_place = flat_at;
		float blend = clamp((detail_distance(flat_at) / (lod_range * CUSTOM0.y) - 0.85) / 0.15, 0.0, 1.0);
		VERTEX = bend(flat_at, mix(VERTEX.y, CUSTOM0.x, blend)) - corner;
	}
}

void fragment() {
	vec3 normal = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	vec3 sun = normalize((VIEW_MATRIX * vec4(world_sun_direction, 0.0)).xyz);
	float light = 0.5 + 0.5 * max(dot(normal, sun), 0.0);
	vec3 shown = color;
	if (ground) {
		for (int i = 0; i < solid_count; ++i) {
			vec2 in_square = flat_place - solid[i];
			if (all(greaterThanEqual(in_square, vec2(0.0))) && all(lessThan(in_square, vec2(solid_side)))) {
				bool edge = any(lessThan(min(in_square, solid_side - in_square), vec2(0.04)));
				shown = solid_color * (edge ? 0.6 : 1.0);
			}
		}
	}
	ALBEDO = shown * light;
}
