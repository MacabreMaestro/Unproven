shader_type spatial;
render_mode unshaded, cull_disabled, skip_vertex_transform, shadows_disabled, depth_draw_never, fog_disabled;
// The shadows of plants: their own model once more, laid flat on the ground away from the sun. Much
// cheaper than the light's shadow map, and leaves never shade each other. The stencil lets every
// pixel get dark only once, however many leaves lie over each other.
stencil_mode read, write, compare_not_equal, 3;

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/plant.gdshaderinc"

uniform float shadow_distance = 60.0;
uniform float darkness = 0.5;

varying float shown;

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y);
	float keep = plant_size(flat_at, INSTANCE_CUSTOM.w);
	vec3 point = (MODEL_MATRIX * vec4(VERTEX * keep, 0.0)).xyz;
	point = plant_bend(point, flat_at, base, clamp(UV.y, 0.0, 1.0), length(MODEL_MATRIX[1].xyz) * keep, INSTANCE_CUSTOM.z);
	// The model's feet follow the ground (unp_terrain_view.cpp), which tells its slope.
	vec2 turn = vec2(MODEL_MATRIX[0].x, MODEL_MATRIX[2].x);
	vec2 rise = vec2(MODEL_MATRIX[0].y, MODEL_MATRIX[2].y);
	vec2 slope = vec2(dot(turn, rise), turn.x * rise.y - turn.y * rise.x) / max(dot(turn, turn), 0.0001);
	float above = max(point.y - dot(slope, point.xz), 0.0);
	// Where the sun's ray through the point meets the sloping ground; not endlessly far in the evening.
	vec2 sun = world_sun_direction.xz / max(world_sun_direction.y, 0.01);
	float way = min(above / max(1.0 + dot(slope, sun), 0.15), 2.5 * above / max(length(sun), 0.01));
	point.xz -= sun * way;
	point.y = dot(slope, point.xz) + 0.03;
	shown = 1.0 - smoothstep(0.7, 1.0, distance(flat_at, world_place.xz) / shadow_distance);
	shown *= step(0.0, dot(CAMERA_POSITION_WORLD - (base + point), up_at(base)));   // not seen from under the ground
	vec3 view = (VIEW_MATRIX * vec4(base + point, 1.0)).xyz;
	VERTEX = view * (1.0 - min(0.004 + 0.02 / max(length(view), 0.1), 0.02));   // a touch nearer than the ground
}

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = darkness * shown * world_state.z;
}
