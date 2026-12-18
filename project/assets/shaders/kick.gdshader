shader_type particles;
// Sand, snow or mud thrown up by something that scrapes the ground (GroundKick): a foot pushing
// off, a slide, a swimmer brushing the sea floor. One short burst. The grains fly off along
// `push`, slow down in the air or water, fall back, slide to a halt on the ground and fade.

uniform vec3 origin = vec3(0.0);          // of the burst, in the scene
uniform mat3 ground = mat3(1.0);          // along the ground, out of it, along the ground: where it is
uniform vec3 push = vec3(0.0, 1.0, 0.0);  // m/s
uniform float scatter = 0.5;              // share of the push the grains differ by
uniform vec2 patch_size = vec2(0.06, 0.1);    // metres they come from, along ground[0] and ground[2]
uniform float weight = 6.0;               // m/s2 downward
uniform float drag = 1.5;                 // 1/s
uniform vec3 drift = vec3(0.0);           // m/s of the wind or the water

float random(uint seed) {
	seed = (seed ^ 61u) ^ (seed >> 16u);
	seed *= 9u;
	seed ^= seed >> 4u;
	seed *= 0x27d4eb2du;
	seed ^= seed >> 15u;
	return float(seed) / 4294967295.0;
}

void start() {
	uint seed = NUMBER * 17u + RANDOM_SEED;
	vec3 r = vec3(random(seed), random(seed + 1u), random(seed + 2u)) * 2.0 - 1.0;
	float size = random(seed + 3u);
	CUSTOM = vec4(0.35 + 0.65 * size * size, 0.0, 0.65 + 0.35 * random(seed + 4u), 0.0);   // size, age, how long it lasts
	TRANSFORM = mat4(1.0);
	TRANSFORM[3].xyz = origin + ground * vec3(r.x * patch_size.x, 0.01, r.z * patch_size.y);
	vec3 q = vec3(random(seed + 5u), random(seed + 6u), random(seed + 7u)) * 2.0 - 1.0;
	float strong = random(seed + 8u);   // most are slow, a few fly far
	VELOCITY = (push * (0.25 + 0.95 * strong * strong) + q * length(push) * scatter * (0.3 + 0.7 * strong));
	COLOR = vec4(1.0, 1.0, 1.0, 0.0);
}

void process() {
	CUSTOM.y += DELTA / LIFETIME;
	vec3 v = mix(VELOCITY, drift, 1.0 - exp(-drag * DELTA));
	v -= normalize(ground[1]) * weight * DELTA;
	float above = dot(TRANSFORM[3].xyz - origin, ground[1]);
	if (above < 0.0) {   // landed: along the ground, to a halt
		TRANSFORM[3].xyz -= ground[1] * above;
		v -= ground[1] * min(dot(v, ground[1]), 0.0);
		v *= exp(-8.0 * DELTA);
	}
	VELOCITY = v;
	TRANSFORM[0].xyz = vec3(CUSTOM.x, 0.0, 0.0);
	TRANSFORM[1].xyz = ground[1] * 0.02;
	TRANSFORM[2].xyz = vec3(0.0, 0.0, 1.0);
	float age = CUSTOM.y / CUSTOM.z;
	COLOR.a = smoothstep(0.0, 0.06, age) * (1.0 - smoothstep(0.45, 1.0, age));
}
