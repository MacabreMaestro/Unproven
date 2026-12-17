shader_type spatial;
render_mode depth_draw_always, cull_disabled, shadows_disabled, ambient_light_disabled;
// The sea near the camera: squares of water in several sizes (UnpTerrainView.set_sea) that slide
// into each other like the ground's tiles. The waves are real shapes; they grow with the depth of
// the water and lie down flat where small objects stop being drawn. What's below shows through and
// gets darker with depth; from below it is the bright underside of the surface. Further out it
// turns into water_far.gdshader.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/sea.gdshaderinc"

uniform float lod_range = 134.4;        // UnpTerrainView.get_sea_base_range()
uniform float waves_to = 250.0;         // distance at which the waves are flat
uniform float far_from = 300.0;         // distance over which it turns into the far sea
uniform float far_to = 600.0;
uniform float absorption = 0.16;        // per metre of water
uniform sampler2D ripple_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

varying vec3 world_pos;
varying vec2 flat_at;
varying float far_share;
varying float crest;

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;
	float cell = MODEL_MATRIX[0].x;   // the mesh is in cells of this many metres
	flat_at = corner.xz + VERTEX.xz * cell;
	float away = detail_distance(flat_at);
	float blend = clamp((away / (lod_range * cell) - 0.85) / 0.15, 0.0, 1.0);
	flat_at -= fract(VERTEX.xz * 0.5) * 2.0 * cell * blend;   // odd corners slide onto even ones
	away = detail_distance(flat_at);
	far_share = smoothstep(far_from, far_to, away);
	float height = 0.0;
	crest = 0.0;
	float calm = 1.0 - smoothstep(0.45, 1.0, away / waves_to);
	if (calm > 0.0) {
		float up = sea_waves(flat_at);
		float strength = sea_strength(sea_depth(flat_at)) * calm;
		height = up * strength;
		crest = up * smoothstep(0.3, 1.0, strength);
	}
	world_pos = bend(flat_at, height);
	VERTEX = (world_pos - corner) / cell;
	NORMAL = vec3(0.0, 1.0, 0.0);
	TANGENT = vec3(1.0, 0.0, 0.0);
	BINORMAL = vec3(0.0, 0.0, -1.0);
}

void fragment() {
	float away = length(VERTEX);
	float storm = world_state.y;
	vec2 drift = world_state.x * vec2(0.04, 0.025);
	// Two patterns of different size and direction; they never line up the same way twice.
	vec2 turned = vec2(flat_at.x * 3.0 + flat_at.y * 2.0, flat_at.y * 3.0 - flat_at.x * 2.0);
	vec2 ripple = texture(ripple_normal, flat_at * (5.0 / 64.0) + drift).rg + texture(ripple_normal, turned * (3.0 / 512.0) - drift.yx).rg - 1.0;
	float strength = mix(0.3, 0.8, storm) * (1.0 - smoothstep(0.3, 1.0, away / far_to));
	vec3 up = up_at(world_pos);
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = (INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz;
	facet = dot(facet, up) < 0.0 ? -facet : facet;
	vec3 world_normal = normalize(facet + vec3(ripple.x, 0.0, ripple.y) * strength);
	bool below = world_haze.w > 0.5 && !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);

	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.08, 0.2, max(storm, smoothstep(0.2, 1.0, away / far_to)));
	if (below) {
		// Straight up you look out; at a flat angle the surface mirrors the deep.
		float window = smoothstep(0.35, 0.75, facing);
		EMISSION = mix(world_water_color, vec3(0.75, 0.95, 0.95) * world_horizon_color, window * 0.35);
		ALPHA = 1.0 - 0.75 * window;
		SPECULAR = 0.0;
	} else {
		vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_texture, SCREEN_UV).r, 1.0);
		float depth = abs(behind.w) > 1e-12 ? max(0.0, VERTEX.z - behind.z / behind.w) : 1000.0;
		float clear = exp(-absorption * depth) * (1.0 - far_share);
		float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.02, 1.0);
		vec3 color = mix(SEA_DEEP, SEA_SHALLOW, exp(-depth * 0.06)) * daylight * (1.0 + 0.5 * clamp(crest, -0.6, 1.0));
		// Foam along the shore, and whitecaps where storm waves break.
		float lace = 0.5 + ripple.x + ripple.y;
		float foam = (1.0 - smoothstep(0.0, 0.5, depth + ripple.x * 0.8)) * 0.6;
		foam = max(foam, smoothstep(0.42, 0.8, crest * (0.55 + 0.9 * lace)) * smoothstep(0.25, 0.7, storm));
		float fresnel = (0.02 + 0.78 * pow(1.0 - facing, 5.0)) * (1.0 - foam);
		vec3 to_eye = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
		vec3 mirrored = reflect(-to_eye, world_normal);
		vec3 sky = mix(world_zenith_color, world_horizon_color, exp(-max(dot(mirrored, up), 0.0) * 4.5));
		float body = (1.0 - fresnel) * (1.0 - foam);
		float cover = 1.0 - clear * body;
		vec3 light = color * (1.0 - clear) * body + sky * fresnel + foam * vec3(0.8, 0.85, 0.87) * daylight * 1.2;
		EMISSION = mix(light / max(cover, 0.01), sea_light(to_eye, up, flat_at), far_share);
		ALPHA = mix(cover, 1.0, far_share);
		SPECULAR = 0.5 * (1.0 - far_share) * (1.0 - foam);
	}
	FOG = world_haze_at(world_pos);
}
