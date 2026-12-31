// Colours and seasons of trees and bushes, shared by their models up close (tree.gdshader) and the
// pictures of them further away (tree_far.gdshader), so one fades into the other unseen.
// INSTANCE_CUSTOM: snow 0..1, model, chance 0..1, damp 0..1 (how much of a rainforest it stands in).
const int DEAD = 13;
const int BROAD_LEAVED = 12;

// src/core/worldgen/forest.h: how many models there are, and which kind each is (kTreeVariants).
const int TREE_MODELS = 52;
const int KIND_OF[52] = int[](0, 0, 0, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 7, 7, 8, 8, 9, 9, 10, 10, 10, 10, 11, 11, 11, 12, 12, 13, 13, 13, 13, 13, 13, 13);
//                                  spruce                     pine                       oak                        birch                      maple                      gnarly                     cactus                     bush                       dry bush                   palm                       rainforest tree                fern                       broad-leaved bush          dead wood
const vec3 BARK[14] = vec3[](vec3(0.085, 0.06, 0.045), vec3(0.16, 0.085, 0.05), vec3(0.085, 0.07, 0.055), vec3(0.5, 0.48, 0.43), vec3(0.11, 0.095, 0.08), vec3(0.13, 0.105, 0.08), vec3(0.075, 0.135, 0.06), vec3(0.1, 0.075, 0.05), vec3(0.2, 0.155, 0.11), vec3(0.17, 0.125, 0.08), vec3(0.135, 0.105, 0.07), vec3(0.06, 0.085, 0.03), vec3(0.06, 0.08, 0.03), vec3(0.33, 0.3, 0.265));
const vec3 LEAVES[14] = vec3[](vec3(0.04, 0.095, 0.05), vec3(0.065, 0.125, 0.05), vec3(0.055, 0.098, 0.03), vec3(0.085, 0.125, 0.042), vec3(0.055, 0.105, 0.032), vec3(0.085, 0.1, 0.052), vec3(0.045, 0.085, 0.042), vec3(0.056, 0.1, 0.034), vec3(0.085, 0.082, 0.045), vec3(0.062, 0.11, 0.04), vec3(0.032, 0.1, 0.026), vec3(0.05, 0.12, 0.03), vec3(0.026, 0.088, 0.026), vec3(0.1, 0.09, 0.05));
const vec3 AUTUMN[14] = vec3[](vec3(0.04, 0.095, 0.05), vec3(0.065, 0.125, 0.05), vec3(0.2, 0.09, 0.024), vec3(0.36, 0.235, 0.03), vec3(0.32, 0.055, 0.016), vec3(0.085, 0.1, 0.052), vec3(0.045, 0.085, 0.042), vec3(0.22, 0.05, 0.026), vec3(0.085, 0.082, 0.045), vec3(0.062, 0.11, 0.04), vec3(0.032, 0.1, 0.026), vec3(0.05, 0.12, 0.03), vec3(0.026, 0.088, 0.026), vec3(0.1, 0.09, 0.05));
const vec3 AUTUMN_TOO[14] = vec3[](vec3(0.04, 0.095, 0.05), vec3(0.065, 0.125, 0.05), vec3(0.25, 0.14, 0.026), vec3(0.4, 0.29, 0.045), vec3(0.4, 0.165, 0.02), vec3(0.085, 0.1, 0.052), vec3(0.045, 0.085, 0.042), vec3(0.28, 0.125, 0.026), vec3(0.085, 0.082, 0.045), vec3(0.062, 0.11, 0.04), vec3(0.032, 0.1, 0.026), vec3(0.05, 0.12, 0.03), vec3(0.026, 0.088, 0.026), vec3(0.1, 0.09, 0.05));
const float SHEDS[14] = float[](0.0, 0.0, 1.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);   // loses its leaves in winter

// Seasons where the camera is: world_season (world_common.gdshaderinc).
#define season world_season
// Metres: models fade into pictures from x to y; pictures fade out from z to w.
uniform vec4 reach = vec4(80.0, 100.0, 2700.0, 3000.0);

int tree_kind(float model) {
	return KIND_OF[clamp(int(model + 0.5), 0, TREE_MODELS - 1)];
}

// Each tree turns in its own time.
float own_time(float amount, float chance) {
	return smoothstep(0.0, 0.45, amount - 0.55 * chance);
}

// And sheds in its own time, at a steady rate: some start a little earlier than others.
float own_shedding(float amount, float chance) {
	return clamp((amount - 0.3 * chance) / 0.7, 0.0, 1.0);
}

vec3 leaf_color(int kind, float chance) {
	vec3 color = LEAVES[kind] * (0.82 + 0.36 * fract(chance * 7.7));
	if (SHEDS[kind] > 0.5) {
		color = mix(color, color * vec3(1.3, 1.25, 0.95), season.x);
		color = mix(color, mix(AUTUMN[kind], AUTUMN_TOO[kind], fract(chance * 5.3)), own_time(season.y, chance));
	}
	return color;
}

// Bark is soaked and dark in rainforest, and dead wood there black with rot.
vec3 bark_color(int kind, float damp) {
	return BARK[kind] * (kind == DEAD ? mix(1.0, 0.07, damp) : kind == 6 ? 1.0 : mix(1.0, 0.4, damp));
}

// How mossy wood is, 0..1: in rainforest nearly all of it, elsewhere one tree in six, and a little of
// the rest. Not in the cold, on cacti or on dry scrub.
float mossiness(int kind, vec4 traits) {
	bool wooded = kind != 5 && kind != 6 && kind != 8 && kind != 9;
	float some = wooded ? (fract(traits.z * 23.7) < 0.17 ? 0.55 : 0.12) : 0.0;
	return mix(some, 1.0, smoothstep(0.1, 0.6, traits.w)) * (1.0 - smoothstep(0.1, 0.35, traits.x));
}

vec3 moss_color(float damp, float fine) {
	return mix(vec3(0.085, 0.115, 0.03), vec3(0.042, 0.092, 0.017), damp) * (0.6 + 0.8 * fine);
}

// Share of its leaves a tree still has.
float leaves_left(int kind, float chance) {
	return 1.0 - SHEDS[kind] * own_shedding(season.z, fract(chance * 3.7));
}

// Light of the sky that comes through a crown from all sides, which shadows on flat cards miss.
vec3 sky_through_leaves() {
	return (world_zenith_color + world_horizon_color) * 0.16;
}

// 0..1 in a fine, even pattern on screen, for fading without blending.
float screen_pattern(vec2 pixel) {
	return fract(52.9829189 * fract(dot(floor(pixel), vec2(0.06711056, 0.00583715))));
}
