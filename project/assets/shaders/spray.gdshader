shader_type particles;
// Spray blown off the waves near the camera in a storm (WeatherEffects). Drops only appear on the
// crests of high waves, and off those that break along a shore, and they fade out before
// they could fall back below where they came from (into the sea).

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/sea.gdshaderinc"
#include "res://assets/shaders/surf.gdshaderinc"

uniform vec2 wind = vec2(10.0, 0.0);   // m/s
uniform float reach = 80.0;            // metres around the camera

float random(uint seed) {
	seed = (seed ^ 61u) ^ (seed >> 16u);
	seed *= 9u;
	seed ^= seed >> 4u;
	seed *= 0x27d4eb2du;
	seed ^= seed >> 15u;
	return float(seed) / 4294967295.0;
}

void start() {
	uint seed = NUMBER * 7u + RANDOM_SEED;
	vec2 at = world_place.xz + (vec2(random(seed), random(seed + 1u)) * 2.0 - 1.0) * reach;
	float depth = sea_depth(at);
	float up = sea_waves(at, 1.0);
	// Only where a crest breaks: off the tops of the highest waves, more of them the rougher it is.
	float size = depth > 3.0 && up > mix(0.55, 0.32, world_state.y) ? 0.25 + 0.4 * random(seed + 3u) : 0.0;
	TRANSFORM = mat4(1.0);
	float height = up * sea_strength(depth);
	vec3 shore = shore_at(at);
	if (shore.z > 0.5 && shore.y > 0.0 && shore.y < mix(20.0, 75.0, world_state.y)) {
		height += surf_height(at, shore);
		float past = fract(surf_phase(at, shore.y));
		size = max(size, past < 0.12 || past > 0.95 ? 0.2 + 0.4 * random(seed + 4u) * world_state.y : 0.0);
	}
	TRANSFORM[3].xyz = bend(at, height + 0.1);
	VELOCITY = vec3(wind.x * 0.55, 1.6 + 1.6 * random(seed + 2u), wind.y * 0.55);
	CUSTOM = vec4(size, 0.0, TRANSFORM[3].y, 0.0);   // size, age 0..1, height it started at
	COLOR.a = 0.0;
}

void process() {
	CUSTOM.y += DELTA / LIFETIME;
	VELOCITY.y -= 4.5 * DELTA;
	VELOCITY.xz = mix(VELOCITY.xz, wind * 0.8, DELTA);
	float size = max(CUSTOM.x * mix(0.5, 2.0, CUSTOM.y), 0.0001);
	TRANSFORM[0].xyz = vec3(size, 0.0, 0.0);
	TRANSFORM[1].xyz = vec3(0.0, size, 0.0);
	TRANSFORM[2].xyz = vec3(0.0, 0.0, size);
	float above = TRANSFORM[3].y - CUSTOM.z;   // metres over where it came off the crest
	COLOR.a = smoothstep(0.0, 0.1, CUSTOM.y) * (1.0 - smoothstep(0.3, 1.0, CUSTOM.y)) * smoothstep(-0.1, 0.4, above);
}
