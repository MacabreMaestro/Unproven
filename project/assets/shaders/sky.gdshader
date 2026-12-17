shader_type sky;
// Outdoor sky: the same light the air takes on with distance, with sun, moon and stars. Higher up
// it gets darker, and in space it is black. LightingRig sets everything from the time of day and
// the weather. Clouds are drawn separately (clouds.gdshader).

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 horizon_color = vec3(0.4);
uniform vec3 zenith_color = vec3(0.1, 0.2, 0.5);
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform vec3 glow = vec3(0.0);
uniform vec3 disc_color = vec3(6.0);
uniform float stars : hint_range(0.0, 1.0) = 0.0;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

void sky() {
	vec3 dir = EYEDIR;
	// The uniforms only change now and then (LightingRig._update_sky); in between the sun follows
	// the light itself, so it glides.
	float same = dot(world_sun_direction, sun_direction);
	vec3 sun_now = abs(same) > 0.9 ? world_sun_direction * sign(same) : sun_direction;
	vec3 light = stars > 0.5 ? -sun_now : sun_now;
	float air;
	vec3 color = sky_light(dir, horizon_color, zenith_color, light, glow, air) * air;
	if (!AT_CUBEMAP_PASS) {
		float clear = world_haze.z;
		float sun = dot(dir, sun_now);
		color += disc_color * smoothstep(0.99988, 0.99995, sun) * clear;
		float seen = max(stars, 1.0 - air);   // in daylight only from space
		float moon = -dot(dir, sun_now);
		color += vec3(0.75, 0.8, 0.9) * smoothstep(0.99984, 0.9999, moon) * seen;
		if (seen > 0.01) {
			vec3 cell = floor(dir * 160.0);
			float seed = hash(cell);
			vec3 center = (cell + 0.5 + (vec3(hash(cell + 7.1), hash(cell + 3.7), hash(cell + 5.3)) - 0.5) * 0.6) / 160.0;
			float spot = 1.0 - smoothstep(0.0006, 0.0016, length(dir - normalize(center) * dot(dir, normalize(center))));
			color += vec3(0.9, 0.95, 1.0) * step(0.988, seed) * spot * seen * (0.3 + 1.2 * hash(cell + 1.9));
		}
	}
	// Under water only what is overhead shows.
	if (world_haze.w > 0.5 && !AT_CUBEMAP_PASS) {
		color = mix(world_water_color * (1.0 + sun_shafts(dir)), color, smoothstep(0.15, 0.4, dir.y));
	}
	COLOR = color;
}
