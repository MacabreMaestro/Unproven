// Rings where raindrops fall on water (water.gdshader, inland_water.gdshader). Needs
// world_common.gdshaderinc; only for spatial shaders (it measures pixels).

// How hard it rains around the camera, 0..1 (WeatherEffects).
global uniform float world_rain;

// Rings spreading where raindrops fall on water, near the camera: a slope (east, south) to add to
// the surface's. `away`: metres from the camera; beyond 40 m, or where a pixel is too coarse for a
// ring, there are none (they would only flicker), though the rain still dulls what the water
// mirrors there (water.gdshader, inland_water.gdshader). Two offset grids of metre cells, each cell
// a drop now and then, more of them the harder it rains. Only in a fragment shader.
vec2 rain_ripples(vec2 flat_at, float away) {
	float pixel = length(fwidth(flat_at));
	float sharp = 1.0 - smoothstep(0.015, 0.035, pixel);
	if (world_rain < 0.02 || away > 40.0 || sharp <= 0.0) {
		return vec2(0.0);
	}
	vec2 slope = vec2(0.0);
	for (int k = 0; k < 2; k++) {
		vec2 p = flat_at + float(k) * vec2(0.5, 0.37);
		vec2 i = floor(p);
		ivec2 c = ivec2(mod(i, 4096.0)) + ivec2(k * 7919, k * 104729);
		vec2 centre = i + 0.3 + 0.4 * vec2(wrapped_hash(c), wrapped_hash(c + ivec2(17, 0)));
		float t = fract(world_state.x * 1.1 + wrapped_hash(c + ivec2(0, 29)));   // a ring every 0.9 s or so
		float falls = step(wrapped_hash(c + ivec2(5, 7) + ivec2(int(world_state.x * 1.1 + wrapped_hash(c + ivec2(0, 29))), 0)), world_rain);
		vec2 d = p - centre;
		float r = length(d);
		float from_ring = (r - t * 0.3) / 0.035;
		float ring = exp(-from_ring * from_ring) * (1.0 - t) * falls;
		slope += (r > 1e-4 ? d / r : vec2(0.0)) * ring * sin(from_ring * 2.4) * 0.5;
	}
	return slope * (1.0 - smoothstep(20.0, 40.0, away)) * sharp;
}
