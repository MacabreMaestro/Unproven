// How the world looks with distance. Everything that reaches past a few hundred metres uses this,
// so ground, sea and objects bend and fade together. WorldView sets the globals every frame.
//
// The drop must match src/core/worldgen/horizon.h, the blending src/core/worldgen/terrain_chunk.h.

global uniform vec4 world_view;          // camera position, w = its height above the ground
global uniform vec4 world_haze;          // start, end (m), silhouettes 0..1, under water 0 or 1
global uniform vec3 world_horizon_color; // linear
global uniform vec3 world_zenith_color;
global uniform vec3 world_sun_direction; // toward the sun or moon
global uniform vec3 world_sun_glow;
global uniform vec3 world_water_color;

const float EARTH_RADIUS = 6371000.0;

// How far something at this horizontal distance sinks below its real height.
float curvature_drop(float distance_flat) {
	return distance_flat * distance_flat / (2.0 * EARTH_RADIUS);
}

// The sky without sun, stars and clouds. Below the horizon it stays the horizon's colour, so
// what fades into it has no edge.
vec3 sky_gradient(vec3 direction, vec3 horizon, vec3 zenith, vec3 sun, vec3 glow) {
	float up = max(direction.y, 0.0);
	vec3 color = mix(zenith, horizon, exp(-up * 4.5));
	float toward_sun = max(dot(direction, sun), 0.0);
	return color + glow * (0.35 * pow(toward_sun, 6.0) + 0.5 * pow(toward_sun, 40.0)) * exp(-up * 2.0);
}

// Fog and storms hide the sky near the horizon, and everything far away with it.
vec3 sky_murk(vec3 color, vec3 direction, vec3 horizon) {
	float murk = 1.0 - world_haze.z;
	return mix(color, horizon, murk * exp(-max(direction.y, 0.0) * mix(14.0, 0.7, murk)));
}

// Colour and strength of the haze at a (bent) world position, for FOG. Clear until close to the
// end of the view distance. What stands above the horizon past it stays a faint silhouette.
vec4 world_haze_at(vec3 position) {
	vec3 to = position - world_view.xyz;
	if (world_haze.w > 0.5) {
		return vec4(world_water_color, 1.0 - exp(-length(to) / world_haze.y * 3.0));
	}
	float flat_distance = length(to.xz);
	vec3 direction = normalize(to);
	float amount = smoothstep(world_haze.x, world_haze.y, flat_distance);
	float above = smoothstep(0.001, 0.016, direction.y + sqrt(2.0 * max(world_view.y, 0.0) / EARTH_RADIUS));
	float silhouette = world_haze.z * above * exp(-flat_distance / 120000.0) * 0.45;
	amount *= 1.0 - silhouette;
	vec3 color = sky_gradient(direction, world_horizon_color, world_zenith_color, world_sun_direction, world_sun_glow);
	return vec4(sky_murk(color, direction, world_horizon_color), amount);
}
