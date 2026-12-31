// Waves that roll in to the shore, break, run up the beach and drain back, for the sea near the
// camera (water.gdshader), the sand they wet (terrain.gdshader) and the spray off them. They come in
// along the shore's own shape: `shore_map` (UnpWorldSurface.make_shore) says how far each place is
// from it. src/core/common/surf.h is the same for what floats and swims: change both together.
// Needs world_common.gdshaderinc.

uniform sampler2D shore_map : filter_linear, repeat_disable;   // red: height of the ground, green: metres to the shore, below 0 on land
uniform vec3 shore_place = vec3(0.0);   // centre on the flat plane, width (0: none yet)

const float SURF_PERIOD = 7.5;    // seconds from one wave to the next: a whole number of them in the sea's hour
const float SURF_COUNT = 480.0;   // that number
const float SURF_SEEN = 180.0;    // metres from the camera from where they fade out, until SURF_GONE
const float SURF_GONE = 290.0;    // (well inside the picture, however far the camera is off its middle)
const float SURF_INLAND = 40.0;   // and how far up a beach they may ever get

// x: height of the ground, y: metres out from the shore, z: how much of this is known here, 0..1.
vec3 shore_at(vec2 flat_at) {
	vec2 from = (flat_at - shore_place.xy) / max(shore_place.z, 1.0);
	float edge = max(abs(from.x), abs(from.y));
	if (shore_place.z < 1.0 || edge > 0.49) {
		return vec3(-64.0, 1000.0, 0.0);
	}
	// They come up slowly with the distance to the camera, never with the picture's edge: that jumps
	// each time it is measured anew.
	float away = length(vec2(distance(flat_at, world_place.xz), world_place.y));
	return vec3(textureLod(shore_map, from + 0.5, 0.0).rg, (1.0 - smoothstep(0.47, 0.49, edge)) * (1.0 - smoothstep(SURF_SEEN, SURF_GONE, away)));
}

// Metres between two waves, and how far out they begin: more in a storm.
float surf_length() {
	return mix(17.0, 30.0, clamp(world_state.y, 0.0, 1.0));
}
float surf_from() {
	return mix(60.0, 100.0, clamp(world_state.y, 0.0, 1.0));
}

// Counts the waves that have come by: a crest passes at every whole number. Bent, so that some
// stretches of the shore are ahead of others and the waves' edges are curved.
float surf_phase(vec2 at, float out_there) {
	float bent = 0.95 * wrapped_noise(at, 80.0) + 0.3 * wrapped_noise(at, 300.0);
	return world_state.x / SURF_PERIOD + max(out_there, 0.0) / surf_length() + bent;
}

// Each wave has its own size, 0.5..1.
float surf_size(float number) {
	return 0.5 + 0.5 * wrapped_hash(ivec2(int(mod(number, SURF_COUNT)), 77));
}

// How high up a beach the largest waves run, metres.
float surf_run_up() {
	return mix(0.22, 2.0, pow(clamp(world_state.y, 0.0, 1.0), 1.2));
}

const float SURF_TURNS = 0.3;   // the part of its time a wave runs up; then it drains
const float SURF_EBB = 0.15;    // how far below the still sea it drains, as a share of the run-up

// Height of the surface above the still sea.
float surf_height(vec2 at, vec3 shore) {
	float from = surf_from();
	if (shore.z <= 0.0 || shore.y > from || shore.y < -SURF_INLAND) {
		return 0.0;
	}
	float storm = clamp(world_state.y, 0.0, 1.0);
	float phase = surf_phase(at, shore.y);
	float number = floor(phase);
	float past = phase - number;
	float size = surf_size(number);
	// Further out: a steep front, a crest, a long back. They grow as the bottom rises under them, up
	// to what that much water can carry: a hand high in still air, taller than a man in a gale.
	float highest = min(mix(0.16, 3.6, pow(storm, 1.3)), 0.1 + 0.65 * max(-shore.x, 0.0)) * (1.0 - smoothstep(0.5 * from, from, shore.y));
	float next = smoothstep(0.78, 1.0, past);
	float rolling = highest * (size * exp(-4.5 * past) * (1.0 - next) + surf_size(number + 1.0) * next * next);
	// On the beach: up fast, back slowly.
	float run = surf_run_up();
	float washing = run * (size * smoothstep(0.0, SURF_TURNS, past) * (1.0 - smoothstep(SURF_TURNS, 1.05, past)) - SURF_EBB);
	return mix(washing, rolling, smoothstep(0.0, 9.0, shore.y)) * shore.z;
}

// How much foam the breaking waves leave on the water, 0..1. `pixel`: metres a pixel covers.
float surf_foam(vec2 at, vec3 shore, float pixel) {
	if (shore.z <= 0.0 || shore.y > surf_from()) {
		return 0.0;
	}
	float storm = clamp(world_state.y, 0.0, 1.0);
	float phase = surf_phase(at, shore.y);
	float number = floor(phase);
	float past = phase - number;
	// The higher the waves, the further out they break and the longer their foam lasts.
	float breaks = mix(11.0, 75.0, storm);
	float broken = 1.0 - smoothstep(breaks * 0.55, breaks, shore.y);
	float lip = smoothstep(0.88, 0.97, past) * surf_size(number + 1.0);
	float trail = (1.0 - smoothstep(0.0, mix(0.35, 0.95, storm), past)) * surf_size(number);
	float strength = broken * max(lip, trail) * mix(0.62, 1.05, storm) * shore.z;
	// A net of foam that tears into flecks as there is less of it.
	float coarse = wrapped_noise(at, 2048.0);
	float fine = wrapped_noise(at.yx + 31.0, 5120.0);
	float web = 1.0 - smoothstep(0.03, 0.2, abs(0.6 * coarse + 0.4 * fine - 0.5));
	float grain = 0.55 * web + 0.45 * fine;
	float torn = strength * smoothstep(1.0 - strength, 1.35 - strength, grain + 0.3);
	return mix(torn, 0.55 * strength, smoothstep(0.3, 1.2, pixel));
}

// How wet the ground is where waves wash over it, 0..1: soaked while they do, then it dries over a
// few waves. `height`: of the ground above the sea.
float surf_wet(vec2 at, float height, vec3 shore) {
	if (height <= -0.05) {
		return 1.0;
	}
	float run = surf_run_up();
	if (shore.z <= 0.0 || height > run + 0.1 || shore.y < -SURF_INLAND) {
		return 0.0;
	}
	float phase = surf_phase(at, shore.y);
	float number = floor(phase);
	float past = phase - number;
	float wet = 0.0;
	for (int k = 0; k < 5; k++) {
		float size = surf_size(number - float(k));
		float share = (height / run + SURF_EBB) / size;   // of this wave's way up
		if (share < 1.05) {
			float age = past + float(k) - (SURF_TURNS + (1.05 - SURF_TURNS) * (1.0 - clamp(share, 0.0, 1.0)));   // waves since it drained from here
			bool reached = k > 0 || smoothstep(0.0, SURF_TURNS, past) > share || past > SURF_TURNS;
			float left = reached ? 1.0 - clamp(age / 4.0, 0.0, 1.0) : 0.0;
			wet = max(wet, left * (1.0 - smoothstep(0.92, 1.05, share)));
		}
	}
	return wet * shore.z;
}
