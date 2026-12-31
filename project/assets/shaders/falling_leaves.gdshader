shader_type particles;
// Leaves falling from the trees near the camera, and in arctic winters snow blown off them
// (FallingLeaves). A few all year, ever more as the leaves turn and fall in autumn, none once a
// tree is bare. Each comes from one of the crowns it is given, in that tree's colour, drifts and
// tumbles in the wind, and fades away just before it would touch the ground.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/tree_common.gdshaderinc"

const int MOST_CROWNS = 48;
uniform vec4 crowns[MOST_CROWNS];        // middle of the crown in the scene; w: its radius (m)
uniform vec4 crown_traits[MOST_CROWNS];  // kind (TreeKind), its own number 0..1, height of the ground in the scene, arctic 0..1
uniform int crown_count = 0;
uniform vec2 wind = vec2(1.0, 0.0);      // m/s

float random(uint seed) {
	seed = (seed ^ 61u) ^ (seed >> 16u);
	seed *= 9u;
	seed ^= seed >> 4u;
	seed *= 0x27d4eb2du;
	seed ^= seed >> 15u;
	return float(seed) / 4294967295.0;
}

void start() {
	uint seed = NUMBER * 13u + RANDOM_SEED;
	int i = clamp(int(random(seed) * float(crown_count)), 0, MOST_CROWNS - 1);
	vec4 crown = crowns[i];
	vec4 traits = crown_traits[i];
	int kind = clamp(int(traits.x + 0.5), 0, 13);
	float chance = traits.y;
	bool snow = traits.w > 0.45 && world_season.w > 0.2;
	float blowing = smoothstep(2.0, 12.0, length(wind));
	float share;
	if (snow) {
		share = 0.35 * world_season.w * (0.25 + 0.75 * blowing);
	} else if (SHEDS[kind] > 0.5) {
		// Some all the time; while it sheds in autumn, many, as long as it has any left.
		share = (0.075 + 0.85 * smoothstep(0.0, 0.1, world_season.z)) * leaves_left(kind, chance);
	} else {
		share = 0.03;   // old needles, and in rainforest a leaf
	}
	// Only as many come as the tree sheds now: the others never start.
	ACTIVE = crown_count > 0 && random(seed + 1u) < share * (0.6 + 0.8 * blowing);
	vec3 inside = vec3(random(seed + 2u), random(seed + 3u), random(seed + 4u)) * 2.0 - 1.0;
	TRANSFORM = mat4(1.0);
	TRANSFORM[3].xyz = crown.xyz + inside * vec3(1.0, 0.55, 1.0) * crown.w;
	VELOCITY = vec3(wind.x * 0.4, -0.3, wind.y * 0.4);
	vec3 color = leaf_color(kind, chance) * (0.75 + 0.5 * random(seed + 5u));
	if (SHEDS[kind] < 0.5) {
		color = mix(color, vec3(0.2, 0.13, 0.06), 0.75);   // needles fall brown
	}
	COLOR = vec4(snow ? vec3(0.86, 0.9, 0.95) : color, 0.0);
	// size, height of the ground, its own number, snow
	USERDATA1 = vec4(0.0);   // x: seconds since it came loose
	CUSTOM = vec4(snow ? 0.04 + 0.04 * random(seed + 6u) : 0.12 + 0.08 * random(seed + 6u), traits.z, random(seed + 7u), snow ? 1.0 : 0.0);
}

void process() {
	float own = CUSTOM.z * 6.2831853;
	bool snow = CUSTOM.w > 0.5;
	// Down at the pace a leaf sinks (snow slower), rocking from side to side, along with the wind.
	float sink = snow ? 0.45 : 0.8;
	vec2 rock = vec2(sin(TIME * 2.6 + own), cos(TIME * 2.1 + own * 1.7)) * (snow ? 0.25 : 0.7);
	VELOCITY.xz = mix(VELOCITY.xz, wind * 0.85 + rock, min(DELTA * 1.6, 1.0));
	VELOCITY.y = mix(VELOCITY.y, -sink + 0.35 * sin(TIME * 3.7 + own * 2.0), min(DELTA * 2.0, 1.0));
	float above = TRANSFORM[3].y - CUSTOM.y;
	// In over half a second, out over the last 0.7 m above the ground, and gone before it.
	USERDATA1.x += DELTA;
	COLOR.a = smoothstep(0.0, 0.6, USERDATA1.x) * smoothstep(0.15, 0.85, above);
	if (above < 0.15) {
		ACTIVE = false;
	}
	// Tumbling as it goes (snow doesn't).
	float spin = snow ? 0.0 : TIME * (1.5 + 2.0 * CUSTOM.z) + own;
	vec3 axis = normalize(vec3(sin(own), 0.6, cos(own * 1.3)));
	float c = cos(spin);
	float s = sin(spin);
	mat3 turn = mat3(
			vec3(c + axis.x * axis.x * (1.0 - c), axis.y * axis.x * (1.0 - c) + axis.z * s, axis.z * axis.x * (1.0 - c) - axis.y * s),
			vec3(axis.x * axis.y * (1.0 - c) - axis.z * s, c + axis.y * axis.y * (1.0 - c), axis.z * axis.y * (1.0 - c) + axis.x * s),
			vec3(axis.x * axis.z * (1.0 - c) + axis.y * s, axis.y * axis.z * (1.0 - c) - axis.x * s, c + axis.z * axis.z * (1.0 - c)));
	TRANSFORM[0].xyz = turn[0] * CUSTOM.x;
	TRANSFORM[1].xyz = turn[1] * CUSTOM.x;
	TRANSFORM[2].xyz = turn[2] * CUSTOM.x;
}
