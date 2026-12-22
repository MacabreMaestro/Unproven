// The waves of the sea, the same as in src/core/common/waves.h. Needs world_common.gdshaderinc.
// MaterialLibrary hands over the waves, WorldView the depths around the camera.

uniform vec4 waves[12];                  // UnpPhysicsWorld.get_waves(): how many in 4096 m (x, z), speed, band + height
uniform sampler2D depth_map : filter_linear, repeat_disable;   // 1 = 64 m deep or more
uniform vec3 depth_place = vec3(0.0, 0.0, 1.0);   // centre on the flat plane, width

float sea_depth(vec2 flat_at) {
	return textureLod(depth_map, (flat_at - depth_place.xy) / depth_place.z + 0.5, 0.0).r * 64.0;
}

// How much of each band of waves there is (band_share() in waves.h).
float sea_band(float band, float storm) {
	return band < 0.5 ? storm * storm : (band < 1.5 ? 0.25 + 0.75 * min(storm * 1.6, 1.0) : 1.0 - 0.35 * storm);
}

// How big the waves are over water this deep: none on the beach, less than half the depth close
// to the shore, all of it far out (wave_strength() in waves.h).
float sea_strength(float depth) {
	float storm = clamp(world_state.y, 0.0, 1.0);
	float shore = clamp((depth - 0.3) / 1.2, 0.0, 1.0);
	float scale = 0.06 + 6.5 * pow(storm, 1.7);
	return shore * min(scale * (0.6 + 0.4 * smoothstep(6.0, 60.0, depth)), 0.05 + 0.3 * depth);
}

// The waves before sea_strength(), about -0.7..1.6 (wave_pattern() in waves.h). Waves shorter than
// about three times `cell` (metres between the mesh's corners) can't be drawn there: they fade out,
// the rest keep their share, so the same surface goes on with less detail.
float sea_waves(vec2 flat_at, float cell) {
	vec2 at = flat_at * (6.2831853 / 4096.0);
	float time = world_state.x;
	float storm = clamp(world_state.y, 0.0, 1.0);
	float sum = 0.0;
	float total = 0.0;
	for (int i = 0; i < 12; i++) {
		float band = floor(waves[i].w);
		float length_ = 4096.0 / length(waves[i].xy);
		float share = fract(waves[i].w) * sea_band(band, storm);
		float shown = smoothstep(2.5 * cell, 4.0 * cell, length_);
		sum += (exp(sin(dot(at, waves[i].xy) - time * waves[i].z)) - 1.266) * share * shown;
		total += share;
	}
	const float TURN = 6.2831853 / 3600.0;
	float group = 0.8 + 0.35 * sin(at.x * 11.0 - at.y * 17.0 - time * 90.0 * TURN) * sin(at.x * 19.0 + at.y * 7.0 + time * 63.0 * TURN);
	return sum / max(total, 1e-6) * group;
}
