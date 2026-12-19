shader_type spatial;
render_mode cull_disabled, shadows_disabled;
// The ground and the sea beyond the tiles, and from space all of them: the map's own picture on the
// sphere, a little below sea level. It lies exactly where the tiles do, so what is seen from above is
// what is there when one comes down.
// The mesh is a disc around the place below the camera: x, z = direction, y = 0 there, 1 at the rim.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/net_picture.gdshaderinc"

uniform float below = 400.0;            // metres under the sea
uniform float reach = 0.1;              // how far around the planet the disc goes, in radians
uniform float even_rings : hint_range(0.0, 1.0) = 0.0;   // near the ground most rings are close by

varying vec3 offset;       // from the place under the camera, its up being +y
varying vec3 world_pos;

void vertex() {
	float angle = reach * mix(pow(VERTEX.y, 4.0), VERTEX.y, even_rings);
	float radius = PLANET_RADIUS - below;
	float half_sine = 0.5 * angle * sinc(0.5 * angle);
	offset = vec3(VERTEX.x * radius * angle * sinc(angle), -below - radius * 2.0 * half_sine * half_sine, VERTEX.z * radius * angle * sinc(angle));
	VERTEX = offset - vec3(0.0, world_view.w, 0.0);   // the mesh sits at the camera
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX *= space_shrink();
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	float flat_length = length(offset.xz);
	vec2 bearing = flat_length > 0.001 ? offset.xz / flat_length : vec2(1.0, 0.0);
	float angle = atan(flat_length, PLANET_RADIUS + offset.y);
	vec2 flat_at = world_place.xz + bearing * angle * PLANET_RADIUS;
	float metres = max(length(dFdx(flat_at)), length(dFdy(flat_at)));
	vec4 ground = ground_picture(flat_at, metres);
	vec3 up = up_at(world_pos);
	ALBEDO = ground.rgb * ground.a;
	EMISSION = sea_light(up, flat_at) * (1.0 - ground.a);
	NORMAL = normalize((VIEW_MATRIX * vec4(up, 0.0)).xyz);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	FOG = world_haze_at(world_pos);
}
