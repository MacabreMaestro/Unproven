shader_type spatial;
render_mode depth_draw_always, cull_disabled, shadows_disabled, ambient_light_disabled;
// Lakes, rivers and oases, on meshes that follow them (UnpWorldSurface.make_water, InlandWaters).
//   Lakes are clear and mirror the sky and the land behind them, until wind ruffles them: then
//   they turn opaque, with small crests.
//   What lies outside the picture they mirror from a ring of the land around (InlandWaters).
//   Rivers are the sea's water (water.gdshader): its colours, its light on the waves, its foam. Their
//   waves are of the same kind but run with the river, quickest in the middle and slower by the banks,
//   higher and whiter the faster it is. Near the camera they are the mesh itself, further off only
//   light. (Only to look at: to the physics a river is level, and pushes alike everywhere.) They fade
//   into the sea where they have come down to its level.
// Close by it looks into the water behind it; further than `far_from` it is one plain colour.
// CUSTOM0: metres down the river, across it, speed, metres outside the shore.
// CUSTOM1: lake 1 / river 0, arctic, oasis (rivers: how much of it shows), how steep it falls.
// CUSTOM2: which way a river runs (x, z), metres between the mesh's corners there.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/rain_ripples.gdshaderinc"
#include "res://assets/shaders/water_motion.gdshaderinc"
#include "res://assets/shaders/cloud_cover.gdshaderinc"

uniform vec2 turn = vec2(1.0);          // -1 in a copy of the map that is turned half way round
uniform float far_from = 600.0;         // metres
uniform float far_to = 1500.0;
uniform float chop : hint_range(0.0, 1.0) = 0.0;   // wind on the water
uniform bool arctic_runs = true;        // arctic rivers: in summer only
uniform float clouds = 0.0;              // how much of the sky they cover, 0..1
uniform vec3 cloud_color = vec3(0.6);    // their colour from below
uniform sampler2D around : filter_linear, repeat_enable;   // colour and height (tangent) of the land around, by direction
uniform sampler2D ripple_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D screen_texture : hint_screen_texture, filter_linear, repeat_disable;

varying vec3 world_pos;
varying vec2 flat_at;
varying vec4 stream;
varying vec4 kind;
varying vec2 runs;           // which way the river runs (east, south)
varying float river_level;   // metres above the sea

const float RIVER_WAVES_TO = 380.0;   // metres from the camera at which the mesh is level (InlandWaters.LEVELS)
// A river's waves, from 11 to 1.5 m long: how steeply each runs on along and across it (radians a
// metre), how often an hour it passes still water (some against the current, so that they churn), height.
const vec4 RIVER_WAVES[8] = {
	vec4(0.571, 0.0, 473.0, 1.0), vec4(0.686, 0.320, -546.0, 0.78), vec4(0.850, -0.491, 622.0, 0.61), vec4(0.859, 1.024, -722.0, 0.46),
	vec4(1.661, -0.353, 818.0, 0.37), vec4(1.335, -1.906, -958.0, 0.28), vec4(2.574, 1.802, 1113.0, 0.21), vec4(3.937, -1.433, -1283.0, 0.16)
};

// Their height (about -0.5..1 of the highest) and slope along and across, `at` metres along and across
// water that runs alike. What is shorter than a few `cell` is left out.
vec3 river_pattern(vec2 at, float cell) {
	vec3 sum = vec3(0.0);
	float time = world_state.x * (6.2831853 / 3600.0);
	for (int i = 0; i < 8; i++) {
		vec4 w = RIVER_WAVES[i];
		float shown = smoothstep(2.0 * cell, 3.5 * cell, 6.2831853 / length(w.xy));
		if (shown > 0.0) {
			float phase = dot(at, w.xy) - time * w.z;
			float rise = exp(sin(phase));
			sum += vec3(rise - 1.266, rise * cos(phase) * w.xy) * w.w * shown;
		}
	}
	return sum / 2.4;
}

// How fast the water runs at a place on a river: quickest in the middle.
float river_run(vec4 at) {
	float q = clamp(abs(at.y) / max(abs(at.y) - at.w, 1.0), 0.0, 1.0);
	return at.z * mix(1.3, 0.3, q * q);
}

// Two sets of waves that the water carries along take turns, so that the quick middle never tears
// them from the slow water by the banks. How far each has come in its turn (seconds), and its share.
const float CARRIED = 5.0;
vec4 river_turns() {
	float one = fract(world_state.x / CARRIED);
	float two = fract(one + 0.5);
	vec2 share = vec2(1.0 - abs(one * 2.0 - 1.0), 1.0 - abs(two * 2.0 - 1.0));
	return vec4((vec2(one, two) - 0.5) * CARRIED, share / length(share));
}

// A river's surface: metres it is raised, and how it slopes along and across.
vec3 river_waves(vec4 at, float cell) {
	float run = river_run(at);
	vec4 turns = river_turns();
	// (The middle has come further than the sides, so a wave leans: the slope across takes it in.)
	float half_wide = max(abs(at.y) - at.w, 1.0);
	float shear = at.z * -2.0 * at.y / (half_wide * half_wide) * step(abs(at.y), half_wide);
	vec3 a = river_pattern(at.xy - vec2(run * turns.x, 0.0), cell);
	vec3 b = river_pattern(at.xy + vec2(137.0 - run * turns.y, 41.0), cell);
	a.z -= a.y * shear * turns.x;
	b.z -= b.y * shear * turns.y;
	float high = (0.05 + 0.085 * run) * smoothstep(0.0, 2.5, -at.w);
	return (a * turns.z + b * turns.w) * high;
}

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;   // meshes are only moved, never turned
	flat_at = corner.xz + VERTEX.xz * turn;
	stream = CUSTOM0;
	kind = CUSTOM1;
	runs = CUSTOM2.xy * turn;
	river_level = VERTEX.y;
	// Waves the mesh is too coarse for show in the light alone.
	float raised = motion_height(flat_at, CUSTOM2.z);
	float calm = 1.0 - smoothstep(0.6, 1.0, sea_detail_distance(flat_at) / RIVER_WAVES_TO);
	if (kind.x < 0.5 && calm > 0.0) {
		raised += river_waves(stream, CUSTOM2.z).x * calm * kind.z * smoothstep(0.15, 1.0, river_level);
	}
	world_pos = bend(flat_at, VERTEX.y + raised);
	// Far off the ground is coarser than the bed is wide: the water is brought a little nearer so
	// that it isn't buried in it.
	vec3 to_eye = world_view.xyz - world_pos;
	float nearer = smoothstep(500.0, 6000.0, length(to_eye)) * mix(0.012, 0.003, kind.x);
	VERTEX = world_pos + to_eye * nearer - corner;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

float behind_at(vec2 uv, mat4 inverse_projection) {
	vec4 p = inverse_projection * vec4(uv * 2.0 - 1.0, textureLod(depth_texture, uv, 0.0).r, 1.0);
	return abs(p.w) > 1e-12 ? p.z / p.w : -1e9;
}

// What stands behind the lake, mirrored in it: a short march over the picture. a = how sure.
vec4 mirrored(vec3 from, vec3 way, mat4 projection, mat4 inverse_projection) {
	float step_ = max(-from.z * 0.04, 0.4);
	vec3 at = from;
	for (int i = 0; i < 22; i++) {
		at += way * step_;
		step_ *= 1.3;
		vec4 clip = projection * vec4(at, 1.0);
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		if (clip.w <= 0.0 || uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
			break;
		}
		float there = behind_at(uv, inverse_projection);
		if (there > at.z && there < from.z * 0.9 && there - at.z < step_ * 2.5) {
			float inside = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
			return vec4(textureLod(screen_texture, uv, 0.0).rgb, smoothstep(0.0, 0.08, inside));
		}
	}
	return vec4(0.0);
}

// How the wind waves of a lake lean, 4..11 m long, running about one way (whole turns of 4096 m
// and of the sea's hour, as everything that moves on the water).
vec2 lake_waves(vec2 at) {
	const vec3 WAVES[4] = { vec3(611.0, 397.0, 2161.0), vec3(733.0, -229.0, 2353.0), vec3(397.0, 811.0, 2203.0), vec3(1009.0, 263.0, 2711.0) };
	vec2 p = at * (6.2831853 / 4096.0);
	float time = world_state.x * (6.2831853 / 3600.0);
	vec2 lean = vec2(0.0);
	for (int i = 0; i < 4; i++) {
		float c = cos(dot(p, WAVES[i].xy) - time * WAVES[i].z);
		lean += WAVES[i].xy * (6.2831853 / 4096.0) * exp(sin(dot(p, WAVES[i].xy) - time * WAVES[i].z)) * c * (0.11 - 0.018 * float(i));
	}
	return -lean;
}

void fragment() {
	bool in_water = world_haze.w > 0.5;
	// Beyond the bank a river's water is cut off a metre and a half out (the mesh reaches 2 m in):
	// enough for where the ground's coarse triangles come out of it, too little for puddles beside it.
	if (stream.w > mix(1.5, 2.5, kind.x) || (!FRONT_FACING && !in_water) || (!arctic_runs && kind.y > 0.5)) {
		discard;
	}
	if (dry_count > 0 && in_dry_space(world_pos)) {
		discard;
	}
	float away = length(VERTEX);
	float far_share = smoothstep(far_from, far_to, away);
	vec3 up = up_at(world_pos);
	float lake = kind.x;
	float oasis = kind.z * lake;
	float shown = mix(kind.z, 1.0, lake);   // a river seeps out of the ground, and gives way to the lakes it meets
	if (shown < 0.004) {
		discard;
	}
	float ruffled = lake * chop * (1.0 - oasis);
	float pixel = length(fwidth(world_pos));

	// The waves, as the surface's slope (-x, -z), and how high it is there.
	vec2 ripple = vec2(0.0);
	float crest = 0.0;
	float foam = 0.0;
	if (lake > 0.5) {
		if (away < 400.0) {
			vec2 drift = world_state.x * vec2(0.04, 0.025);
			ripple = (texture(ripple_normal, flat_at * (5.0 / 64.0) + drift).rg * 2.0 - 1.0) * mix(0.02, 0.3, ruffled)
					+ (texture(ripple_normal, flat_at.yx * (2.0 / 64.0) - drift).rg * 2.0 - 1.0) * mix(0.012, 0.2, ruffled);
			// Wind waves, short as the water is small: lines that run with the wind, a few metres apart.
			ripple += lake_waves(flat_at) * ruffled * 0.45;
			ripple *= 1.0 - smoothstep(60.0, 400.0, away);
		}
		foam = smoothstep(0.35, 0.7, ripple.x + ripple.y) * smoothstep(0.4, 0.9, ruffled) * 0.7;
	} else if (far_share < 1.0) {
		vec3 waves = river_waves(stream, pixel);
		vec2 along = normalize(runs + vec2(1e-5, 0.0));
		ripple = -(along * waves.y + vec2(-along.y, along.x) * waves.z);
		float run = river_run(stream);
		crest = waves.x / (0.05 + 0.085 * run);
		// White water: flecks on the crests where it runs fast, all of it where it falls. They lie in the
		// water and are carried along with it.
		float falls = smoothstep(0.03, 0.35, kind.w);
		float much = smoothstep(0.9, 4.5, run) * smoothstep(0.1, 1.1, crest) * 0.75 + falls * (0.6 + 0.3 * crest);
		much += smoothstep(-1.6, -0.2, stream.w) * smoothstep(1.2, 3.5, stream.z) * 0.3;   // against the banks
		if (much > 0.02) {
			vec4 turns = river_turns();
			float blur = smoothstep(0.3, 1.5, pixel);
			much = clamp(much, 0.0, 0.95);
			vec2 stretched = stream.xy * vec2(0.6, 1.0);   // longer the way it runs
			foam = (motion_foam(stretched - vec2(run * turns.x * 0.6, 0.0), much, 4096.0, blur) * turns.z
					+ motion_foam(stretched + vec2(137.0 - run * turns.y * 0.6, 41.0), much, 4096.0, blur) * turns.w) * 0.8;
		}
	}
	ripple += rain_ripples(flat_at, away);
	vec3 stirred = motion_at(flat_at, (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz, pixel);   // by what moves in it
	ripple -= stirred.xy * mix(1.0, 0.55, lake);   // gently on a lake: it mirrors, and would throw the hills about
	float disturbed = max(ruffled, 0.8 * world_rain);   // what the surface still mirrors
	foam = clamp(max(foam, stirred.z * 0.85), 0.0, 1.0);

	vec3 world_normal = normalize(up + vec3(ripple.x, 0.0, ripple.y));
	bool below = in_water && !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.06, 0.4, max(ruffled, 1.0 - lake));
	float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.006, 1.0) * light_at(up);
	if (below) {
		// (Snell's window: out to about 49 degrees from straight up; its edge sharp, so the surface
		// overhead shows as a bright round opening in a darker mirror.)
		float window = smoothstep(0.55, 0.72, facing);
		EMISSION = mix(water_light(up), vec3(0.75, 0.95, 0.95) * world_horizon_color, window * 0.35);
		// The waves overhead ripple the light that comes through, so the surface shows as a moving
		// sheet from below (the closer the clearer: further off the water hides it).
		float ripple = pow(facing, 12.0);
		EMISSION *= 0.7 + 0.6 * ripple;
		ALPHA = 1.0 - 0.75 * window * (0.6 + 0.4 * ripple);
		SPECULAR = 0.0;
	} else {
		float depth = 1000.0;
		if (far_share < 1.0) {
			depth = max(0.0, VERTEX.z - behind_at(SCREEN_UV, INV_PROJECTION_MATRIX));
		}
		// Lakes are clear; a puddle in the desert is mud.
		vec3 body = mix(vec3(0.012, 0.06, 0.07), vec3(0.02, 0.085, 0.085), ruffled);
		float murk = mix(0.07, 0.8, ruffled);
		if (lake < 0.5) {   // as the sea is (water.gdshader)
			vec3 lit = normalize(world_sun_direction + up);
			body = mix(sea_deep(), sea_shallow(), exp(-depth * 0.16));
			body *= 1.0 + 0.5 * clamp(crest, -0.6, 1.0) + 1.1 * (dot(world_normal, lit) - dot(up, lit)) * (1.0 - far_share);
			murk = mix(0.42, 0.17, world_warmth);
		}
		body = mix(body, vec3(0.15, 0.115, 0.07), oasis);
		murk = mix(murk, 3.5, oasis);
		float clear = exp(-murk * depth) * (1.0 - far_share);
		clear *= mix(0.72, 1.0, lake);   // a brook a hand deep is seen too: running water is never still enough to look through

		vec3 to_eye = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
		float mirror = 0.0;
		vec3 sky = vec3(0.0);
		if (lake > 0.5) {
			// Ruffled by the wind it still mirrors the sky, unevenly from wave to wave, which is
			// how its waves show; only the land in it breaks up.
			mirror = (0.03 + 0.85 * pow(1.0 - facing, 4.0)) * mix(1.0, 0.6, disturbed) * (1.0 - 0.75 * oasis);
			vec3 way = reflect(-to_eye, world_normal);
			way = normalize(way + up * max(0.02 - dot(way, up), 0.0));   // never down into the water
			float rise = max(dot(way, up), 0.0);
			sky = mix(world_zenith_color, world_horizon_color, exp(-rise * 4.5));
			// Clouds, about as many as there are (they are drawn after the water, so it can't see them).
			vec2 up_there = way.xz / (rise + 0.12) * 900.0;
			float billows = 0.65 * wrapped_noise(up_there, 16.0) + 0.35 * wrapped_noise(up_there, 40.0);
			sky = mix(sky, cloud_color, smoothstep(0.74 - 0.75 * clouds, 1.02 - 0.75 * clouds, billows));
			// The land around, wherever it isn't on the screen.
			vec4 land_there = textureLod(around, vec2(atan(way.z, way.x) / 6.2831853 + 0.5, 0.5), 0.0);
			float edge = 0.012 + 0.1 * land_there.a;
			float sharp_land = 1.0 - smoothstep(0.3, 0.7, disturbed);
			sky = mix(land_there.rgb * daylight * 1.5, sky, mix(1.0, smoothstep(land_there.a - edge, land_there.a + edge, rise + 0.3 * edge * ripple.x), 0.3 + 0.7 * sharp_land));
			// What stands on the screen, mirrored: only on fairly still water. Choppy, its ripples
			// pick far apart places from pixel to pixel and it flickers.
			if (world_quality > 0.5 && mirror > 0.04 && away < 2500.0 && sharp_land > 0.0) {
				vec4 land = mirrored(VERTEX, normalize((VIEW_MATRIX * vec4(way, 0.0)).xyz), PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
				sky = mix(sky, land.rgb, land.a * sharp_land);
			}
		} else {
			// The sky alone, most of it at a flat angle: that is what makes the waves show.
			vec3 way = reflect(-to_eye, world_normal);
			way = normalize(way + up * max(0.03 - dot(way, up), 0.0));
			sky = mix(world_zenith_color, world_horizon_color, exp(-max(dot(way, up), 0.0) * 4.0));
			mirror = (0.03 + 0.7 * pow(1.0 - clamp(dot(world_normal, to_eye), 0.0, 1.0), 5.0)) * (1.0 - 0.35 * world_rain);
		}
		// Rings and wakes: the side of each wave that leans away from the eye mirrors the sky, the other
		// shows the dark of the water (as in the sea's shader).
		float lean = dot(stirred.xy, -to_eye.xz / max(length(to_eye.xz), 0.2)) * (1.0 - far_share);
		mirror = clamp(mirror + max(-lean, 0.0) * 1.1, 0.0, 0.85);
		clear *= 1.0 - clamp(lean * 1.6, 0.0, 0.6);
		mirror *= 1.0 - foam;
		float see_through = clear * (1.0 - mirror) * (1.0 - foam);
		float cover = 1.0 - see_through;
		vec3 light = body * daylight * (1.0 - clear) * (1.0 - mirror) * (1.0 - foam) + sky * mirror + foam * vec3(0.8, 0.86, 0.88) * daylight;
		// The sun glinting off it, only where the eye is at the right angle: a sharp path on still
		// water, sparkles on choppy. Where a pixel covers several ripples it is a dimmer sheen, so
		// it never flashes from frame to frame.
		float blur = smoothstep(0.15, 1.2, pixel);
		vec3 mirrored_sun = reflect(-to_eye, normalize(mix(world_normal, up, blur * 0.85)));
		float sharp = mix(5000.0, 700.0, max(ruffled, 1.0 - lake));
		float sun_glint = pow(max(dot(mirrored_sun, world_sun_direction), 0.0), sharp) * pow(sharp / 700.0, 0.25)
				* mix(1.0, 0.45, ruffled) * (1.0 - foam) * (1.0 - far_share) * (1.0 - 0.6 * oasis) * mix(0.6, 1.0, lake);
		if (sun_glint > 0.002) {
			sun_glint *= sun_glitter_at(world_view.xz + world_pos.xz - world_view.xyz.xz);
		}
		light += vec3(1.0, 0.94, 0.82) * sun_glint * 4.0;
		cover = max(cover, min(sun_glint * 4.0, 1.0));
		EMISSION = light / max(cover, 0.01);
		// Down at the level of the sea the sea takes over.
		// Where a river comes down to the sea it fades out over its last metre of height: the sea's
		// surface, with its waves, takes over, and the two never lie one in the other.
		// By its banks it thins out, over the ground's large facets as well, so it has no hard edge.
		float thick = smoothstep(0.0, 0.2, depth * max(facing, 0.15) * mix(1.8, 1.0, lake)) * smoothstep(1.5, 0.2, stream.w);
		thick = max(thick, foam * smoothstep(1.2, -0.3, stream.w));
		ALPHA = cover * mix(smoothstep(0.15, 1.0, river_level) * shown * mix(thick, 1.0, far_share), 1.0, lake);
		SPECULAR = 0.0;   // its own glint instead: the engine's flashes on ripples in a wind
	}
	FOG = world_haze_at(world_pos);
}
