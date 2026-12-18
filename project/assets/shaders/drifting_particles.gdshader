shader_type particles;
// Things carried by the weather around the camera: rain, blowing dust and snow (WeatherEffects).
// They fill a box around the camera and move with the world, not with the camera. A particle
// that leaves the box comes back in on the other side, so walking or flying through them looks
// like moving through weather that goes on everywhere, and there are always the same number.
// One that lands on a roof or the ground (the height-field collider) starts again at the top.

uniform vec3 centre = vec3(0.0);       // of the box, in the scene: the camera
uniform mat3 box_basis = mat3(1.0);    // its axes: east, up, south where the camera is
uniform vec3 half_size = vec3(15.0);   // metres
uniform vec3 velocity = vec3(0.0, -9.0, 0.0);   // in the scene
uniform float spread = 0.1;            // share by which speeds differ
uniform float swirl = 0.0;             // m/s of wandering, for dust and snow
uniform float rise = 0.0;              // share of the box's height dust is lifted to, 0..1
uniform float frozen = 0.0;            // 1: everything hangs in the air
uniform float length_ = 0.5;           // metres the streak of a particle is long at most

float random(uint seed) {
	seed = (seed ^ 61u) ^ (seed >> 16u);
	seed *= 9u;
	seed ^= seed >> 4u;
	seed *= 0x27d4eb2du;
	seed ^= seed >> 15u;
	return float(seed) / 4294967295.0;
}

// How fast this particle goes now.
vec3 moving(vec4 custom, float time) {
	vec3 v = velocity * (1.0 + spread * (custom.y - 0.5) * 2.0);
	if (swirl > 0.0) {
		float phase = custom.z * 40.0;
		v += box_basis * vec3(sin(time * 0.9 + phase), sin(time * 1.7 + phase * 1.3) * 0.6, cos(time * 1.1 + phase * 0.7)) * swirl;
	}
	return v;
}

// Where in the box a particle may be: blowing dust stays low.
float box_top(float size) {
	return rise > 0.0 ? -half_size.y + 2.0 * half_size.y * rise * size : half_size.y;
}

void start() {
	uint seed = NUMBER * 13u + RANDOM_SEED;
	CUSTOM = vec4(0.4 + 0.6 * random(seed + 3u), random(seed + 4u), random(seed + 5u), 0.0);   // size, speed, phase
	if (RESTART_POSITION) {
		vec3 local = (vec3(random(seed), random(seed + 1u), random(seed + 2u)) * 2.0 - 1.0) * half_size;
		local.y = mix(-half_size.y, box_top(CUSTOM.x), random(seed + 1u));
		TRANSFORM = mat4(1.0);
		TRANSFORM[3].xyz = centre + box_basis * local;
	}
	VELOCITY = frozen > 0.5 ? vec3(0.0) : moving(CUSTOM, TIME);
	COLOR = vec4(1.0, 1.0, 1.0, 0.0);
}

void process() {
	vec3 v = moving(CUSTOM, TIME);
	VELOCITY = frozen > 0.5 ? vec3(0.0) : v;
	vec3 local = (TRANSFORM[3].xyz - centre) * box_basis;   // = transpose(box_basis) * offset
	float top = box_top(CUSTOM.x);
	if (COLLIDED && frozen < 0.5) {
		local.y = top;   // landed: again from the top
	}
	// Out of the box on one side: in on the other.
	local.xz = mod(local.xz + half_size.xz, 2.0 * half_size.xz) - half_size.xz;
	if (local.y < -half_size.y) {
		local.y += half_size.y + top;
	} else if (local.y > top) {
		local.y -= half_size.y + top;
	}
	TRANSFORM[3].xyz = centre + box_basis * local;
	// The streak lies along the way it moves; the size goes in the first axis.
	vec3 along = length(v) > 0.001 ? normalize(v) : box_basis[1];
	TRANSFORM[0].xyz = vec3(CUSTOM.x, 0.0, 0.0);
	TRANSFORM[1].xyz = along * length_ * mix(0.6, 1.0, CUSTOM.x);
	TRANSFORM[2].xyz = vec3(0.0, 0.0, 1.0);
	// Fade at the edges of a ball inside the box, so nothing pops in or out; dust along the
	// ground only at the sides, as its box stands on the ground.
	float edge = rise > 0.0 ? length(local.xz / half_size.xz) : length(local / half_size);
	COLOR.a = 1.0 - smoothstep(0.7, 0.98, edge);
}
