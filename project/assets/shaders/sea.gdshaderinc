// The waves of the sea, the same as in src/core/common/waves.h. Needs world_common.gdshaderinc.
// MaterialLibrary hands over the waves, WorldView the depths around the camera.

uniform vec4 waves[12];                  // UnpPhysicsWorld.get_waves(): how many in 4096 m (x, z), speed, band + height
uniform vec4 next_waves[12];             // the same for the way the waves are turning to (MaterialLibrary.set_sea_heading)
uniform float sea_turned = 1.0;          // 0: all `waves`, 1: all `next_waves`
uniform vec4 foam_drift = vec4(2.0, 1.0, 2.0, 1.0);   // foam's drift for each of the two, in SEA_DRIFT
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
// to the shore, half from 6 m deep, twice that 60 m deep and more (wave_strength() in waves.h).
float sea_strength(float depth) {
	float storm = clamp(world_state.y, 0.0, 1.0);
	float shore = clamp((depth - 0.3) / 1.2, 0.0, 1.0);
	float scale = min(0.2 + 6.5 * pow(storm, 1.7) * (1.0 + smoothstep(0.45, 0.8, storm)), 9.0);   // sea_scale() in waves.h
	return shore * min(scale * (0.5 + 0.5 * smoothstep(6.0, 60.0, depth)), 0.05 + 0.3 * depth);
}

// One heading's waves (heading_pattern() in waves.h), and how steeply they slope along x and z
// (per unit of `at`). Waves shorter than about three times `cell` (metres between the mesh's
// corners) can't be drawn there: they fade out, the rest keep their share, so the same surface
// goes on with less detail.
vec3 sea_heading(vec2 at, float time, float storm, float cell, bool next) {
	vec3 sum = vec3(0.0);
	float total = 0.0;
	for (int i = 0; i < 12; i++) {
		vec4 w = next ? next_waves[i] : waves[i];
		float band = floor(w.w);
		float length_ = 4096.0 / length(w.xy);
		float share = fract(w.w) * sea_band(band, storm);
		float shown = smoothstep(2.5 * cell, 4.0 * cell, length_);
		float phase = dot(at, w.xy) - time * w.z;
		float rise = exp(sin(phase));
		sum += vec3(rise - 1.266, rise * cos(phase) * w.xy) * share * shown;
		total += share;
	}
	return sum / max(total, 1e-6);
}

// The waves before sea_strength(), about -0.7..1.6 (wave_pattern() in waves.h), and their slope
// along x and z (metres of the pattern per metre): for the light on them (water.gdshader), so it
// runs smoothly over the mesh's triangles instead of showing each one.
vec3 sea_waves_slope(vec2 flat_at, float cell) {
	const float PER_METRE = 6.2831853 / 4096.0;
	vec2 at = flat_at * PER_METRE;
	float time = world_state.x;
	float storm = clamp(world_state.y, 0.0, 1.0);
	vec3 sum = vec3(0.0);
	if (sea_turned < 1.0) {
		sum += (1.0 - sea_turned) * sea_heading(at, time, storm, cell, false);
	}
	if (sea_turned > 0.0) {
		sum += sea_turned * sea_heading(at, time, storm, cell, true);
	}
	const float TURN = 6.2831853 / 3600.0;
	float a = at.x * 11.0 - at.y * 17.0 - time * 90.0 * TURN;
	float b = at.x * 19.0 + at.y * 7.0 + time * 63.0 * TURN;
	float group = 0.8 + 0.35 * sin(a) * sin(b);
	vec2 group_slope = 0.35 * (cos(a) * sin(b) * vec2(11.0, -17.0) + sin(a) * cos(b) * vec2(19.0, 7.0));
	return vec3(sum.x * group, (sum.yz * group + sum.x * group_slope) * PER_METRE);
}

// The waves before sea_strength(), about -0.7..1.6 (wave_pattern() in waves.h).
float sea_waves(vec2 flat_at, float cell) {
	return sea_waves_slope(flat_at, cell).x;
}

// Foam patches that drift with the waves, 0..1 around 0.5: `cells` across 4096 m.
float sea_foam_patches(vec2 flat_at, float cells) {
	float t = world_state.x * SEA_DRIFT;
	float a = sea_turned < 1.0 ? wrapped_noise(flat_at - foam_drift.xy * t, cells) : 0.0;
	float b = sea_turned > 0.0 ? wrapped_noise(flat_at - foam_drift.zw * t, cells) : 0.0;
	return mix(a, b, sea_turned);
}

// Where whitecaps gather: the large foam patches (above) less 0.5, about -0.5..0.5. Close up they
// break the crests into caps (water.gdshader); further away, where single crests aren't drawn, the
// flecks seen from afar gather in the same places (sea_far), so the one turns into the other.
float sea_cap_patches(vec2 flat_at) {
	return 0.6 * sea_foam_patches(flat_at, 1024.0) + 0.4 * sea_foam_patches(flat_at, 256.0) - 0.5;
}
