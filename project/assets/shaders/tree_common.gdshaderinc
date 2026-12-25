// Colours and seasons of trees and bushes, shared by their models up close (tree.gdshader) and the
// pictures of them further away (tree_far.gdshader), so one fades into the other unseen.
// INSTANCE_CUSTOM: snow 0..1, model, chance 0..1, desert 0..1.

// src/core/worldgen/forest.h: how many models there are, and which kind each is (kTreeVariants).
const int TREE_MODELS = 43;
const int KIND_OF[43] = int[](0, 0, 0, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 7, 7, 8, 8, 9, 9, 10, 10, 10, 10, 11, 11, 11);
//                                  spruce                     pine                       oak                        birch                      maple                      gnarly                     cactus                     bush                       dry bush                   palm                       rainforest tree                fern
const vec3 BARK[12] = vec3[](vec3(0.085, 0.06, 0.045), vec3(0.16, 0.085, 0.05), vec3(0.085, 0.07, 0.055), vec3(0.5, 0.48, 0.43), vec3(0.11, 0.095, 0.08), vec3(0.13, 0.105, 0.08), vec3(0.075, 0.135, 0.06), vec3(0.1, 0.075, 0.05), vec3(0.2, 0.155, 0.11), vec3(0.17, 0.125, 0.08), vec3(0.135, 0.105, 0.07), vec3(0.06, 0.085, 0.03));
const vec3 LEAVES[12] = vec3[](vec3(0.04, 0.095, 0.05), vec3(0.065, 0.125, 0.05), vec3(0.055, 0.098, 0.03), vec3(0.085, 0.125, 0.042), vec3(0.055, 0.105, 0.032), vec3(0.085, 0.1, 0.052), vec3(0.045, 0.085, 0.042), vec3(0.056, 0.1, 0.034), vec3(0.085, 0.082, 0.045), vec3(0.062, 0.11, 0.04), vec3(0.032, 0.1, 0.026), vec3(0.05, 0.12, 0.03));
const vec3 AUTUMN[12] = vec3[](vec3(0.04, 0.095, 0.05), vec3(0.065, 0.125, 0.05), vec3(0.2, 0.09, 0.024), vec3(0.36, 0.235, 0.03), vec3(0.32, 0.055, 0.016), vec3(0.085, 0.1, 0.052), vec3(0.045, 0.085, 0.042), vec3(0.22, 0.05, 0.026), vec3(0.085, 0.082, 0.045), vec3(0.062, 0.11, 0.04), vec3(0.032, 0.1, 0.026), vec3(0.05, 0.12, 0.03));
const vec3 AUTUMN_TOO[12] = vec3[](vec3(0.04, 0.095, 0.05), vec3(0.065, 0.125, 0.05), vec3(0.25, 0.14, 0.026), vec3(0.4, 0.29, 0.045), vec3(0.4, 0.165, 0.02), vec3(0.085, 0.1, 0.052), vec3(0.045, 0.085, 0.042), vec3(0.28, 0.125, 0.026), vec3(0.085, 0.082, 0.045), vec3(0.062, 0.11, 0.04), vec3(0.032, 0.1, 0.026), vec3(0.05, 0.12, 0.03));
const float SHEDS[12] = float[](0.0, 0.0, 1.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0);   // loses its leaves in winter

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
