shader_type sky;
// Outdoor sky: the same gradient the haze fades into, with sun, moon, stars and drifting clouds.
// LightingRig sets everything from the time of day and the weather.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 horizon_color = vec3(0.4);
uniform vec3 zenith_color = vec3(0.1, 0.2, 0.5);
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform vec3 moon_direction = vec3(0.0, -1.0, 0.0);
uniform vec3 glow = vec3(0.0);
uniform vec3 disc_color = vec3(6.0);
uniform vec3 cloud_color = vec3(0.9);
uniform float stars : hint_range(0.0, 1.0) = 0.0;
uniform float clouds : hint_range(0.0, 1.0) = 0.35;   // share of the sky they cover
uniform vec2 cloud_offset = vec2(0.0);
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 light = stars > 0.5 ? moon_direction : sun_direction;
	vec3 color = sky_gradient(dir, horizon_color, zenith_color, light, glow);
	float cover = 0.0;
	if (dir.y > 0.01) {
		vec2 at = dir.xz / (dir.y + 0.12);
		float n = texture(cloud_noise, at * 0.09 + cloud_offset).r * 0.65 + texture(cloud_noise, at * 0.31 + cloud_offset * 2.2).r * 0.35;
		float edge = mix(0.78, 0.2, clouds);
		cover = smoothstep(edge, edge + 0.22, n) * smoothstep(0.01, 0.16, dir.y);
		float thick = smoothstep(edge + 0.05, edge + 0.5, n);
		color = mix(color, cloud_color * mix(1.0, 0.72, thick) + glow * 0.3 * pow(max(dot(dir, light), 0.0), 8.0), cover * 0.9);
	}
	if (!AT_CUBEMAP_PASS) {
		float clear = 1.0 - cover;
		float above = smoothstep(-0.01, 0.01, dir.y);
		float sun = dot(dir, sun_direction);
		color += disc_color * smoothstep(0.99988, 0.99995, sun) * above * clear;
		float moon = dot(dir, moon_direction);
		color += vec3(0.75, 0.8, 0.9) * smoothstep(0.99984, 0.9999, moon) * above * clear * stars;
		if (stars > 0.01) {
			vec3 cell = floor(dir * 160.0);
			float seed = hash(cell);
			vec3 center = (cell + 0.5 + (vec3(hash(cell + 7.1), hash(cell + 3.7), hash(cell + 5.3)) - 0.5) * 0.6) / 160.0;
			float spot = 1.0 - smoothstep(0.0006, 0.0016, length(dir - normalize(center) * dot(dir, normalize(center))));
			color += vec3(0.9, 0.95, 1.0) * step(0.988, seed) * spot * stars * clear * above * (0.3 + 1.2 * hash(cell + 1.9));
		}
	}
	color = sky_murk(color, dir, horizon_color);
	// Under water only what is overhead shows.
	if (world_haze.w > 0.5 && !AT_CUBEMAP_PASS) {
		color = mix(world_water_color, color, smoothstep(0.15, 0.4, dir.y));
	}
	COLOR = color;
}
