#[compute]
#version 450
// One step of the waves that things make in water (WaterMotion): a square of heights around the
// camera, moved on by the wave equation. What moves pushes water up where it comes and leaves a
// hollow where it was; everything else (rings, the wake of a boat, the swell over something that
// surfaces) follows from that by itself, for anything of any size. The cost is that of the square,
// however much moves in it.
// A texel is always the same place in the world (every `size` cells), so the square follows the
// camera without anything being moved.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

// r: metres above the water's level, g: a step ago, b: foam, 0..1.
layout(set = 0, binding = 0, rgba16f) uniform restrict readonly image2D before;
layout(set = 0, binding = 1, rgba16f) uniform restrict writeonly image2D after;

struct Mover {
	vec4 now;     // place (metres from the square's corner), the way it is longest
	vec4 was;     // the same a step ago
	vec4 body;    // half its length and width, metres of water it takes the place of: now, a step ago
	vec4 stirs;   // foam it makes
};
layout(set = 0, binding = 2, std430) restrict readonly buffer Movers {
	Mover movers[];
};

layout(push_constant, std430) uniform Step {
	ivec2 corner;        // the square's first cell, now
	ivec2 corner_before; // and a step ago
	int size;            // cells along a side
	int around;          // cells after which places repeat
	int first;           // of `movers`
	int count;
	float cell;          // metres
	float speed;         // (speed of its waves * time / cell) squared
	float keep;          // of the motion, per step
	float level_out;     // of the height, per step
	float foam_keep;
	float highest;       // metres
	float unused_a;
	float unused_b;
} step_;

int wrap(int a, int n) {
	return ((a % n) + n) % n;
}

// How much of a mover is over a place: 1 in it, 0 outside, rounded at the ends.
float over(vec2 at, vec4 place, vec2 half_size) {
	vec2 d = at - place.xy;
	vec2 q = abs(vec2(dot(d, place.zw), dot(d, vec2(-place.w, place.z)))) / half_size;
	float r = pow(pow(q.x, 2.5) + pow(q.y, 2.5), 0.4);
	float soft = clamp(step_.cell / min(half_size.x, half_size.y), 0.25, 1.0);
	return 1.0 - smoothstep(1.0 - soft, 1.0 + soft, r);
}

void main() {
	ivec2 texel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 local = ivec2(wrap(texel.x - step_.corner.x, step_.size), wrap(texel.y - step_.corner.y, step_.size));
	// Which of its places a texel stood for a step ago: another one means the water there is new.
	ivec2 moved = step_.corner - step_.corner_before + local;
	moved = ivec2(wrap(moved.x + step_.around / 2, step_.around), wrap(moved.y + step_.around / 2, step_.around)) - step_.around / 2;
	if (any(lessThan(moved, ivec2(0))) || any(greaterThanEqual(moved, ivec2(step_.size)))) {
		imageStore(after, texel, vec4(0.0));
		return;
	}
	vec4 here = imageLoad(before, texel);
	// Its neighbours; at the square's edge, itself.
	vec4 around[8];
	const ivec2 TO[8] = ivec2[8](ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1), ivec2(1, 1), ivec2(-1, 1), ivec2(1, -1), ivec2(-1, -1));
	for (int i = 0; i < 8; i++) {
		ivec2 to = clamp(local + TO[i], ivec2(0), ivec2(step_.size - 1)) - local;
		around[i] = imageLoad(before, ivec2(wrap(texel.x + to.x, step_.size), wrap(texel.y + to.y, step_.size)));
	}
	vec4 sides = around[0] + around[1] + around[2] + around[3];
	vec4 corners = around[4] + around[5] + around[6] + around[7];
	float bend = (4.0 * sides.r + corners.r - 20.0 * here.r) / 6.0;
	float height = here.r + (here.r - here.g) * step_.keep + bend * step_.speed;
	// The finest ripples, no longer than two cells, are smoothed out.
	height += (sides.r * 0.25 - here.r) * 0.02;
	height *= step_.level_out;
	float last = here.r;
	float foam = mix(here.b, sides.b * 0.25, 0.04) * step_.foam_keep;

	vec2 at = (vec2(local) + 0.5) * step_.cell;
	for (int i = step_.first; i < step_.first + step_.count; i++) {
		Mover mover = movers[i];
		if (any(greaterThan(abs(at - mover.now.xy), vec2(mover.body.x + mover.body.y + 2.0 * step_.cell) + abs(mover.now.xy - mover.was.xy)))) {
			continue;
		}
		float now = over(at, mover.now, mover.body.xy);
		float pushed = now * mover.body.z - over(at, mover.was, mover.body.xy) * mover.body.w;
		height += pushed;
		last += pushed;
		// Waves don't run through what is in the water.
		float inside = now * 0.05 * smoothstep(0.0, 0.05, mover.body.z);
		height *= 1.0 - inside;
		last *= 1.0 - inside;
		foam += now * mover.stirs.x;
	}
	// Where the water is thrown up steeply it breaks.
	float steep = length(vec2(around[0].r - around[1].r, around[2].r - around[3].r)) / (2.0 * step_.cell);
	foam += smoothstep(0.45, 1.0, steep) * 0.05;
	// Nothing comes back from the square's edge.
	ivec2 to_edge = min(local, step_.size - 1 - local);
	float edge = smoothstep(0.0, float(step_.size) * 0.06, float(min(to_edge.x, to_edge.y)));
	float kept = mix(0.9, 1.0, edge);
	height = clamp(height * kept, -step_.highest, step_.highest);
	last = clamp(last * kept, -step_.highest, step_.highest);
	if (abs(height) < 1e-5 && abs(last) < 1e-5) {
		height = 0.0;
		last = 0.0;
	}
	imageStore(after, texel, vec4(height, last, clamp(foam, 0.0, 1.0), 0.0));
}
