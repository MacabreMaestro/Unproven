shader_type spatial;
render_mode depth_draw_always, cull_disabled, shadows_disabled, ambient_light_disabled;
// The sea near the camera: squares of water in several sizes (UnpTerrainView.set_sea) that slide
// into each other like the ground's tiles. Waves are only as fine as the triangles can show. What's
// below is seen bent through the ripples and gets darker with depth; from below it is the bright
// underside of the surface. Further out it turns into water_far.gdshader.
// Wave and ripple lengths divide 4096 m, so moving the scene's origin never shows.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform float lod_range = 134.4;        // UnpTerrainView.get_sea_base_range()
uniform float far_from = 1000.0;        // distance over which it turns into the far sea
uniform float far_to = 2000.0;
uniform float absorption = 0.16;        // per metre of water
uniform float refraction_strength = 0.03;
uniform sampler2D ripple_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float choppiness : hint_range(0.0, 1.0) = 0.25; // raised by the storm
uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

varying vec3 world_pos;
varying vec2 flat_at;
varying float far_share;

// One wave: `count` of them in 4096 m along each axis.
float wave(vec2 at, vec2 count, float speed, float reach, float distance_) {
	float length_ = 4096.0 / length(count);
	float shown = length_ * reach;   // further away the triangles are too large for it
	float strength = 1.0 - smoothstep(0.4 * shown, shown, distance_);
	return sin(dot(at, count) * (6.2831853 / 4096.0) + TIME * speed) * strength * length_;
}

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;
	float cell = MODEL_MATRIX[0].x;   // the mesh is in cells of this many metres
	flat_at = corner.xz + VERTEX.xz * cell;
	float away = detail_distance(flat_at);
	float blend = clamp((away / (lod_range * cell) - 0.85) / 0.15, 0.0, 1.0);
	flat_at -= fract(VERTEX.xz * 0.5) * 2.0 * cell * blend;   // odd corners slide onto even ones
	away = detail_distance(flat_at);
	far_share = smoothstep(far_from, far_to, away);
	float reach = lod_range / 6.0;
	float height = wave(flat_at, vec2(41.0, 57.0), 0.95, reach, away) * 0.011
			+ wave(flat_at, vec2(-97.0, 71.0), 1.25, reach, away) * 0.010
			+ wave(flat_at, vec2(163.0, -118.0), 1.7, reach, away) * 0.009
			+ wave(flat_at, vec2(89.0, 311.0), 2.2, reach, away) * 0.008;
	world_pos = bend(flat_at, height * mix(0.12, 1.0, choppiness));
	VERTEX = (world_pos - corner) / cell;
	NORMAL = vec3(0.0, 1.0, 0.0);
	TANGENT = vec3(1.0, 0.0, 0.0);
	BINORMAL = vec3(0.0, 0.0, -1.0);
}

void fragment() {
	float away = length(VERTEX);
	vec2 drift = vec2(TIME * 0.04, TIME * 0.024);
	vec3 near = mix(texture(ripple_normal, flat_at * (4.0 / 64.0) + drift).rgb,
			texture(ripple_normal, flat_at * (7.0 / 64.0) - drift.yx).rgb, 0.5);
	vec3 far = mix(texture(ripple_normal, flat_at * (3.0 / 1024.0) + drift * 0.1).rgb,
			texture(ripple_normal, flat_at * (11.0 / 1024.0) - drift.yx * 0.2).rgb, 0.5);
	vec2 ripple = mix(near, far, smoothstep(60.0, 700.0, away) * 0.8 + 0.1).xy * 2.0 - 1.0;
	float strength = mix(0.35, 1.3, choppiness) * (1.0 - 0.7 * far_share);
	vec3 up = up_at(world_pos);
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = (INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz;
	facet = dot(facet, up) < 0.0 ? -facet : facet;
	vec3 world_normal = normalize(facet + vec3(ripple.x, 0.0, ripple.y) * strength);
	bool below = world_view.w < 0.0 && !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);

	vec2 uv = clamp(SCREEN_UV + ripple * refraction_strength * (0.5 + choppiness), vec2(0.001), vec2(0.999));
	vec4 behind_view = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, texture(depth_texture, uv).r, 1.0);
	behind_view.xyz /= behind_view.w;
	if (behind_view.z > VERTEX.z) {   // in front of the water: don't bend it
		uv = SCREEN_UV;
		behind_view = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, texture(depth_texture, uv).r, 1.0);
		behind_view.xyz /= behind_view.w;
	}
	vec3 behind = textureLod(screen_texture, uv, 0.0).rgb;

	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.06, 0.2, max(choppiness, smoothstep(200.0, 2000.0, away)));
	if (below) {
		// Straight up you look out; at a flat angle the surface mirrors the deep.
		EMISSION = mix(world_water_color, behind * vec3(0.75, 0.95, 0.95), smoothstep(0.35, 0.75, facing));
		SPECULAR = 0.0;
	} else {
		float depth = max(0.0, VERTEX.z - behind_view.z);
		float clear = exp(-absorption * depth);
		float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.02, 1.0);
		vec3 tint = mix(SEA_DEEP, SEA_SHALLOW, exp(-depth * 0.06)) * daylight;
		vec3 color = mix(tint, behind * mix(vec3(1.0), SEA_SHALLOW * 2.0, 1.0 - clear), clear);
		float foam = (1.0 - smoothstep(0.0, 0.5, depth + ripple.x * 0.8)) * 0.45 * daylight;
		float fresnel = 0.02 + 0.78 * pow(1.0 - facing, 5.0);
		vec3 to_eye = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
		vec3 mirrored = reflect(-to_eye, world_normal);
		vec3 sky = mix(world_zenith_color, world_horizon_color, exp(-max(dot(mirrored, up), 0.0) * 4.5));
		EMISSION = mix(mix(color + foam, sky, fresnel), sea_light(to_eye, up), far_share);
		SPECULAR = 0.5 * (1.0 - far_share);
	}
	FOG = world_haze_at(world_pos);
}
