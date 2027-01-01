shader_type spatial;
render_mode depth_draw_always, cull_disabled, shadows_disabled, ambient_light_disabled;
// Lakes, rivers and oases, on meshes that follow them (UnpWorldSurface.make_water, InlandWaters).
//   Lakes are clear and mirror the sky and the land behind them, until wind ruffles them: then
//   they turn opaque, with small crests.
//   What lies outside the picture they mirror from a ring of the land around (InlandWaters).
//   Rivers are nearly as clear and mirror nothing. Their surface always moves: small waves, lines
//   of the current and eddies, quickest in the middle and slower by the banks (only to look at:
//   the physics pushes alike everywhere). They foam where they are steep, and fade into the sea
//   where they have come down to its level.
// The surface itself is level: the ripples are only light. Close by it looks into the water
// behind it; further than `far_from` it is one plain colour.
// CUSTOM0: metres down the river, across it, speed, metres outside the shore.
// CUSTOM1: lake 1 / river 0, arctic, oasis (rivers: how much of it shows), how steep it falls.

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
varying float river_level;   // metres above the sea

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;   // meshes are only moved, never turned
	flat_at = corner.xz + VERTEX.xz * turn;
	// (Its corners are some 8 m apart: only large waves move them, the others show in the light.)
	world_pos = bend(flat_at, VERTEX.y + motion_height(flat_at, 8.0));
	stream = CUSTOM0;
	kind = CUSTOM1;
	river_level = VERTEX.y;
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

// A river's surface at a place on it (metres across and along): how it leans. Everything on it is
// carried `gone` metres down the river; eddies turn slowly as they go.
vec2 river_ripple(vec2 at, float gone, float turn_by, float strong) {
	vec2 p = at - vec2(0.0, gone);
	// Eddies: here and there the water turns around a point that drifts along.
	vec2 cell = floor(p / 12.0);
	float h = fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
	vec2 middle = (cell + 0.35 + 0.3 * vec2(h, fract(h * 17.3))) * 12.0;
	vec2 from = p - middle;
	float near = smoothstep(3.2, 0.0, length(from)) * step(0.6, h);
	float angle = near * (2.5 + turn_by) * (fract(h * 5.1) > 0.5 ? 1.0 : -1.0);
	p = middle + vec2(from.x * cos(angle) - from.y * sin(angle), from.x * sin(angle) + from.y * cos(angle));
	vec2 broad = texture(ripple_normal, p * vec2(0.07, 0.028)).rg * 2.0 - 1.0;    // lines of the current
	vec2 small = texture(ripple_normal, p.yx * vec2(0.13, 0.19) + 0.4).rg * 2.0 - 1.0;   // small waves
	return broad * (0.5 + 0.5 * strong) + small * (0.35 + 0.65 * strong) + from * near * 0.12;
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
	float speed = stream.z;
	float ruffled = lake * chop * (1.0 - oasis);

	// Ripples: drifting on lakes; in rivers two sets that run with the water and take turns, so
	// that water of different speeds never tears the pattern.
	vec2 ripple = vec2(0.0);
	float foam = 0.0;
	if (away < 400.0) {
		float fade = 1.0 - smoothstep(60.0, 400.0, away);
		if (lake > 0.5) {
			vec2 drift = world_state.x * vec2(0.04, 0.025);
			ripple = (texture(ripple_normal, flat_at * (5.0 / 64.0) + drift).rg * 2.0 - 1.0) * mix(0.02, 0.3, ruffled)
					+ (texture(ripple_normal, flat_at.yx * (2.0 / 64.0) - drift).rg * 2.0 - 1.0) * mix(0.012, 0.2, ruffled);
			// Wind waves, short as the water is small: lines that run with the wind, a few metres apart.
			ripple += lake_waves(flat_at) * ruffled * 0.45;
		} else {
			float phase = fract(world_state.x * 0.25);
			float other = fract(phase + 0.5);
			float half_wide = max(abs(stream.y) - stream.w, 1.0);
			float to_bank = clamp(abs(stream.y) / half_wide, 0.0, 1.0);
			float run = speed * mix(1.15, 0.35, to_bank * to_bank);
			vec2 at = stream.yx;
			vec2 a = river_ripple(at, run * 4.0 * phase, phase, smoothstep(0.8, 3.0, speed));
			vec2 b = river_ripple(at + vec2(13.0, 31.0), run * 4.0 * other, other, smoothstep(0.8, 3.0, speed));
			ripple = mix(a, b, abs(phase * 2.0 - 1.0)) * 0.2;
		}
		ripple *= fade;
	}
	ripple += rain_ripples(flat_at, away);
	vec3 stirred = motion_at(flat_at, (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz, length(fwidth(world_pos)));   // by what moves in it
	ripple -= stirred.xy * mix(1.0, 0.55, lake);   // gently on a lake: it mirrors, and would throw the hills about
	float disturbed = max(ruffled, 0.8 * world_rain);   // what the surface still mirrors
	float steep = kind.w;
	float falling;
	// White where it falls, streaks where it runs fast.
	if (steep > 0.1 && away < 4000.0) {
		// Falling water: long strands that run down it, denser and looser patches among them.
		float run = world_state.x * (1.5 + 2.5 * speed);
		float strands = texture(ripple_normal, vec2(stream.y * 0.11, (stream.x * 1.2 - run) * 0.012)).r
				+ 0.6 * texture(ripple_normal, vec2(stream.y * 0.31 + 0.4, (stream.x * 1.2 - run * 1.3) * 0.03)).g;
		falling = smoothstep(0.12, 0.5, steep) * mix(0.35, 1.0, smoothstep(0.62, 0.98, strands)) * (1.0 - smoothstep(-0.8, 1.2, stream.w + 2.0 * strands - 1.6));
	} else {
		falling = smoothstep(0.12, 0.5, steep) * 0.75;
	}
	foam = (1.0 - lake) * max(falling, smoothstep(0.03, 0.2, steep) * smoothstep(0.1, 0.5, ripple.x + ripple.y) * 0.7);
	foam = max(foam, smoothstep(0.35, 0.7, ripple.x + ripple.y) * smoothstep(0.4, 0.9, ruffled) * 0.7);
	foam = max(foam, stirred.z * 0.85);

	vec3 world_normal = normalize(up + vec3(ripple.x, 0.0, ripple.y));
	bool below = in_water && !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.06, 0.4, max(ruffled, 1.0 - lake));
	float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.006, 1.0) * light_at(up);
	// The ripples of a river catch the light of the sky on the side turned to the sun.
	float glint = (1.0 - lake) * dot(ripple, normalize(world_sun_direction.xz + vec2(1e-4, 0.0)));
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
		// Lakes are clear, rivers carry silt, arctic ones are pale with ground rock; a puddle in the
		// desert is mud.
		vec3 lake_color = mix(vec3(0.012, 0.06, 0.07), vec3(0.02, 0.085, 0.085), ruffled);
		vec3 river_color = mix(vec3(0.035, 0.12, 0.12), vec3(0.2, 0.42, 0.5), kind.y);
		vec3 body = mix(river_color, lake_color, lake);
		body = mix(body, vec3(0.15, 0.115, 0.07), oasis);
		float murk = mix(mix(0.5, 1.4, kind.y), mix(0.07, 0.8, ruffled), lake);
		murk = mix(murk, 3.5, oasis);
		float clear = exp(-murk * depth) * (1.0 - far_share);
		clear *= 1.0 - 0.35 * (1.0 - lake) * smoothstep(0.0, 0.25, abs(glint));
		float edge_foam = (1.0 - lake) * (1.0 - smoothstep(0.0, 0.35, depth + ripple.x * 0.6)) * smoothstep(1.2, 3.0, speed) * 0.35;
		foam = max(foam, edge_foam * (1.0 - far_share));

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
		}
		// Rings and wakes: the side of each wave that leans away from the eye mirrors the sky, the other
		// shows the dark of the water (as in the sea's shader).
		float lean = dot(stirred.xy, -to_eye.xz / max(length(to_eye.xz), 0.2)) * (1.0 - far_share);
		if (lean < 0.0) {
			sky = mix(sky, world_horizon_color, 1.0 - lake);
			mirror = clamp(mirror - lean * 1.1, 0.0, 0.85);
		}
		clear *= 1.0 - clamp(lean * 1.6, 0.0, 0.6);
		mirror *= 1.0 - foam;
		float see_through = clear * (1.0 - mirror) * (1.0 - foam);
		float cover = 1.0 - see_through;
		body *= 1.0 + clamp(glint * 3.0, -0.45, 1.6);
		vec3 light = body * daylight * (1.0 - clear) * (1.0 - mirror) * (1.0 - foam) + sky * mirror + foam * vec3(0.8, 0.86, 0.88) * daylight;
		// A river mirrors nothing, but its waves show: a dull sheen, light crests and dark troughs.
		float sheen = (1.0 - lake) * (1.0 - foam) * (1.0 - far_share) * clamp(0.06 + 0.25 * pow(1.0 - facing, 3.0) + 1.0 * glint, 0.0, 0.45);
		light = mix(light, world_horizon_color * vec3(0.62, 0.74, 0.72) * (1.0 + glint) * cover, sheen);
		light += world_horizon_color * vec3(0.62, 0.74, 0.72) * sheen * (1.0 - cover);
		cover = mix(cover, 1.0, sheen);
		// The sun glinting off it, only where the eye is at the right angle: a sharp path on still
		// water, sparkles on choppy. Where a pixel covers several ripples it is a dimmer sheen, so
		// it never flashes from frame to frame.
		float pixel = length(fwidth(world_pos));
		float blur = smoothstep(0.15, 1.2, pixel);
		vec3 mirrored_sun = reflect(-to_eye, normalize(mix(world_normal, up, blur * 0.85)));
		float sharp = mix(5000.0, 700.0, max(ruffled, 1.0 - lake));
		float sun_glint = pow(max(dot(mirrored_sun, world_sun_direction), 0.0), sharp) * pow(sharp / 700.0, 0.25)
				* mix(1.0, 0.45, ruffled) * (1.0 - foam) * (1.0 - far_share) * (1.0 - 0.6 * oasis) * mix(0.35, 1.0, lake);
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
		float thick = smoothstep(0.0, 0.2, depth * max(facing, 0.15)) * smoothstep(1.5, 0.2, stream.w);
		ALPHA = cover * mix(smoothstep(0.15, 1.0, river_level) * shown * mix(thick, 1.0, far_share), 1.0, lake);
		SPECULAR = 0.0;   // its own glint instead: the engine's flashes on ripples in a wind
	}
	FOG = world_haze_at(world_pos);
}
