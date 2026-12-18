// The waves of the sea, the same as in src/core/common/waves.h. Needs world_common.gdshaderinc.
// MaterialLibrary hands over the waves, WorldView the depths around the camera.

uniform vec4 waves[6];                   // UnpPhysicsWorld.get_waves(): how many in 4096 m (x, z), speed, height
uniform sampler2D depth_map : filter_linear, repeat_disable;   // 1 = 64 m deep or more
uniform vec3 depth_place = vec3(0.0, 0.0, 1.0);   // centre on the flat plane, width

float sea_depth(vec2 flat_at) {
	return textureLod(depth_map, (flat_at - depth_place.xy) / depth_place.z + 0.5, 0.0).r * 64.0;
}

// How big the waves are over water this deep: none on the beach, about as high as the water is
// deep close to the shore, twice that far out (wave_strength() in waves.h).
float sea_strength(float depth) {
	float shore = clamp((depth - 0.3) / 1.2, 0.0, 1.0);
	return shore * (0.7 + 1.3 * smoothstep(6.0, 60.0, depth)) * (0.85 + 0.65 * world_state.y);
}

// Height of the waves before sea_strength(), about -1.5..1.5 m.
float sea_waves(vec2 flat_at) {
	vec2 at = flat_at * (6.2831853 / 4096.0);
	float time = world_state.x;
	float sum = 0.0;
	for (int i = 0; i < 6; i++) {
		sum += (exp(sin(dot(at, waves[i].xy) - time * waves[i].z)) - 1.266) * waves[i].w;
	}
	const float TURN = 6.2831853 / 3600.0;
	float group = 0.8 + 0.35 * sin(at.x * 11.0 - at.y * 17.0 - time * 90.0 * TURN) * sin(at.x * 19.0 + at.y * 7.0 + time * 63.0 * TURN);
	return sum * group;
}
