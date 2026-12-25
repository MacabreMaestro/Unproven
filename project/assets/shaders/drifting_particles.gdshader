shader_type particles;
// Things carried around the camera: rain, blowing dust and snow, and what floats in the water
// (WeatherEffects).
// They fill a box around the camera and move with the world, not with the camera. A particle
// that leaves the box comes back in on the other side, so walking or flying through them looks
// like moving through weather that goes on everywhere, and there are always the same number.
// Rain that lands on a roof or the ground (the height-field collider) lies there as a little splash
// for a moment (`splash_time`; streak.gdshader draws it, told by COLOR.b) and starts again at the
// top. That needs nothing more than the drops there already are.
//
// Dust and snow (`rise` > 0) keep to the ground: their heights are counted from the ground under
// them (`ground_map`, made by WeatherEffects), so they are blown up and over hills, and most of
// them stay low. Layers that stand for weather further away (`far_after` > 0) get smaller and
// slower the further a particle is from the camera, as if it were that much further away.
// Zooming is handled when drawing (streak.gdshader).

#include "res://assets/shaders/particle_ground.gdshaderinc"

uniform vec3 centre = vec3(0.0);       // of the box, in the scene: the camera
uniform mat3 box_basis = mat3(1.0);    // its axes: east, up, south where the camera is
uniform vec3 half_size = vec3(15.0);   // metres
uniform vec3 velocity = vec3(0.0, -9.0, 0.0);   // in the scene
uniform float spread = 0.1;            // share by which speeds differ
uniform float swirl = 0.0;             // m/s of wandering, for dust and snow
uniform float rise = 0.0;              // dust and snow: share of the box's height they reach, 0..1
uniform float far_after = 0.0;         // metres; > 0: smaller and slower with distance (see above)
uniform float frozen = 0.0;            // 1: everything hangs in the air
uniform float ceiling_ = 1e9;           // none higher than this over the camera: the water's surface
uniform float floor_ = -1e9;           // none lower than this over the camera: the water's surface
uniform float floor_fade = 1.5;        // metres above it over which they fade out
uniform float length_ = 0.5;           // metres the streak of a particle is long at most
uniform float splash_time = 0.0;       // seconds a drop that lands splashes; 0: none

float random(uint seed) {
	seed = (seed ^ 61u) ^ (seed >> 16u);
	seed *= 9u;
	seed ^= seed >> 4u;
	seed *= 0x27d4eb2du;
	seed ^= seed >> 15u;
	return float(seed) / 4294967295.0;
}

// How much further away this particle seems than it is: 1 close by.
float seems_further(vec3 local) {
	return far_after > 0.0 ? 1.0 + length(local) / far_after : 1.0;
}

// How fast this particle goes now.
vec3 moving(vec4 custom, float time, float further) {
	vec3 v = velocity * (1.0 + spread * (custom.y - 0.5) * 2.0);
	if (swirl > 0.0) {
		float phase = custom.z * 40.0;
		// Wandering: side to side, and up and down in little hops.
		v += box_basis * vec3(sin(time * 0.9 + phase) + 0.5 * sin(time * 2.3 + phase * 2.1),
				0.8 * sin(time * 1.7 + phase * 1.3) + 0.4 * sin(time * 3.1 + phase * 0.6),
				cos(time * 1.1 + phase * 0.7) + 0.5 * cos(time * 2.7 + phase * 1.7)) * swirl;
	}
	return v / further;
}

// How high above the ground dust may be: smaller grains fly higher.
float dust_top(float size) {
	return 2.0 * half_size.y * rise * mix(0.6, 1.0, size);
}

// A height for dust starting again: most of it close to the ground.
float dust_height(float size, float r) {
	return dust_top(size) * r * r;
}

void start() {
	uint seed = NUMBER * 13u + RANDOM_SEED;
	CUSTOM = vec4(0.4 + 0.6 * random(seed + 3u), random(seed + 4u), random(seed + 5u), 0.0);   // size, speed, phase
	if (RESTART_POSITION) {
		vec3 local = (vec3(random(seed), random(seed + 1u), random(seed + 2u)) * 2.0 - 1.0) * half_size;
		if (rise > 0.0) {
			local.y = ground_below(local.xz) + dust_height(CUSTOM.x, random(seed + 1u));
		}
		TRANSFORM = mat4(1.0);
		TRANSFORM[3].xyz = centre + box_basis * local;
	}
	vec3 local = (TRANSFORM[3].xyz - centre) * box_basis;
	VELOCITY = frozen > 0.5 ? vec3(0.0) : moving(CUSTOM, TIME, seems_further(local));
	COLOR = vec4(1.0, 1.0, 1.0, 0.0);
}

void process() {
	vec3 local = (TRANSFORM[3].xyz - centre) * box_basis;   // = transpose(box_basis) * offset
	float further = seems_further(local);
	vec3 v = moving(CUSTOM, TIME, further);
	VELOCITY = frozen > 0.5 ? vec3(0.0) : v;
	if (rise > 0.0) {
		// Dust and snow: counted from the ground under them.
		float ground = ground_below(local.xz);
		float above = local.y - ground;
		local.xz = mod(local.xz + half_size.xz, 2.0 * half_size.xz) - half_size.xz;
		ground = ground_below(local.xz);
		float top = dust_top(CUSTOM.x);
		if (frozen < 0.5 && (above < 0.0 || above > top || COLLIDED)) {
			above = dust_height(CUSTOM.x, random(NUMBER * 7u + uint(TIME * 10.0)));
		}
		local.y = ground + above;
	} else if (CUSTOM.w > 0.0) {
		// Splashing where it landed (CUSTOM.w: how far along, 0..1); then again from the top.
		VELOCITY = vec3(0.0);
		v = vec3(0.0);
		if (frozen < 0.5) {
			CUSTOM.w += DELTA / splash_time;
		}
		if (CUSTOM.w >= 1.0) {
			CUSTOM.w = 0.0;
			local.y = half_size.y * 0.999;   // just inside: the top edge itself wraps round to the bottom
		}
		local = mod(local + half_size, 2.0 * half_size) - half_size;
	} else {
		if (COLLIDED && frozen < 0.5) {
			// Only one that has just come down onto it splashes, not one that started inside it.
			if (splash_time > 0.0 && COLLISION_DEPTH < 0.4 && local.y < half_size.y - 0.5) {
				CUSTOM.w = 0.001;   // lies on what it hit
				VELOCITY = vec3(0.0);
				v = vec3(0.0);
				local += (COLLISION_NORMAL * COLLISION_DEPTH) * box_basis;
			} else {
				local.y = half_size.y * 0.999;   // landed: again from the top (just inside it: the edge wraps round)
			}
		}
		// Out of the box on one side: in on the other.
		local = mod(local + half_size, 2.0 * half_size) - half_size;
	}
	TRANSFORM[3].xyz = centre + box_basis * local;
	// The streak lies along the way it moves; the size goes in the first axis.
	vec3 along = length(v) > 0.001 ? normalize(v) : box_basis[1];
	TRANSFORM[0].xyz = vec3(CUSTOM.x / further, 0.0, 0.0);
	TRANSFORM[1].xyz = along * length_ * mix(0.6, 1.0, CUSTOM.x) / further;
	TRANSFORM[2].xyz = vec3(0.0, 0.0, 1.0);
	// Fade at the edges of a ball inside the box, so nothing pops in or out; dust only at the
	// sides, as it keeps to the ground.
	float edge = rise > 0.0 ? length(local.xz / half_size.xz) : length(local / half_size);
	COLOR.b = CUSTOM.w > 0.0 ? min(CUSTOM.w, 0.98) : 1.0;   // < 1: a splash this far along
	COLOR.a = (1.0 - smoothstep(0.7, 0.98, edge)) * step(local.y, ceiling_) * smoothstep(floor_, floor_ + floor_fade, local.y);
}
