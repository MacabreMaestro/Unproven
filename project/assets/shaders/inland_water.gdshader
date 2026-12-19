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
// CUSTOM1: lake 1 / river 0, arctic, oasis, how steep it falls.

#include "res://assets/shaders/world_common.gdshaderinc"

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
	world_pos = bend(flat_at, VERTEX.y);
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

// A river's surface at a place on it (metres across and along): how it leans. Everything on it is
// carried `gone` metres down the river; eddies turn slowly as they go.
vec2 river_ripple(vec2 at, float gone, float turn_by, float strong) {
	vec2 p = at - vec2(0.0, gone);
	// Eddies: here and there the water turns around a point that drifts along.
	vec2 cell = floor(p / 7.0);
	float h = fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
	vec2 middle = (cell + 0.35 + 0.3 * vec2(h, fract(h * 17.3))) * 7.0;
	vec2 from = p - middle;
	float near = smoothstep(2.4, 0.0, length(from)) * step(0.45, h);
	float angle = near * (2.5 + turn_by) * (fract(h * 5.1) > 0.5 ? 1.0 : -1.0);
	p = middle + vec2(from.x * cos(angle) - from.y * sin(angle), from.x * sin(angle) + from.y * cos(angle));
	vec2 broad = texture(ripple_normal, p * vec2(0.11, 0.045)).rg * 2.0 - 1.0;    // lines of the current
	vec2 small = texture(ripple_normal, p.yx * vec2(0.21, 0.3) + 0.4).rg * 2.0 - 1.0;   // small waves
	return broad * (0.5 + 0.5 * strong) + small * (0.35 + 0.65 * strong) + from * near * 0.12;
}

void fragment() {
	bool in_water = world_haze.w > 0.5;
	if (stream.w > mix(3.4, 2.5, kind.x) || (!FRONT_FACING && !in_water) || (!arctic_runs && kind.y > 0.5)) {
		discard;
	}
	float away = length(VERTEX);
	float far_share = smoothstep(far_from, far_to, away);
	vec3 up = up_at(world_pos);
	float lake = kind.x;
	float oasis = kind.z;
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
			ripple = (texture(ripple_normal, flat_at * (5.0 / 64.0) + drift).rg * 2.0 - 1.0) * mix(0.02, 0.55, ruffled)
					+ (texture(ripple_normal, flat_at.yx * (2.0 / 64.0) - drift).rg * 2.0 - 1.0) * mix(0.012, 0.35, ruffled);
		} else {
			float phase = fract(world_state.x * 0.25);
			float other = fract(phase + 0.5);
			float half_wide = max(abs(stream.y) - stream.w, 1.0);
			float to_bank = clamp(abs(stream.y) / half_wide, 0.0, 1.0);
			float run = speed * mix(1.15, 0.35, to_bank * to_bank);
			vec2 at = stream.yx;
			vec2 a = river_ripple(at, run * 4.0 * phase, phase, smoothstep(0.8, 3.0, speed));
			vec2 b = river_ripple(at + vec2(13.0, 31.0), run * 4.0 * other, other, smoothstep(0.8, 3.0, speed));
			ripple = mix(a, b, abs(phase * 2.0 - 1.0)) * 0.3;
		}
		ripple *= fade;
	}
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

	vec3 world_normal = normalize(up + vec3(ripple.x, 0.0, ripple.y));
	bool below = in_water && !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.06, 0.4, max(ruffled, 1.0 - lake));
	float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.01, 1.0) * light_at(up);
	// The ripples of a river catch the light of the sky on the side turned to the sun.
	float glint = (1.0 - lake) * dot(ripple, normalize(world_sun_direction.xz + vec2(1e-4, 0.0)));
	if (below) {
		float window = smoothstep(0.35, 0.75, facing);
		EMISSION = mix(world_water_color, vec3(0.75, 0.95, 0.95) * world_horizon_color, window * 0.35);
		ALPHA = 1.0 - 0.75 * window;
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
			mirror = (0.03 + 0.85 * pow(1.0 - facing, 4.0)) * (1.0 - ruffled) * (1.0 - 0.75 * oasis);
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
			sky = mix(land_there.rgb * daylight * 1.5, sky, smoothstep(land_there.a - edge, land_there.a + edge, rise + 0.3 * edge * ripple.x));
			if (world_quality > 0.5 && mirror > 0.04 && away < 2500.0) {
				vec4 land = mirrored(VERTEX, normalize((VIEW_MATRIX * vec4(way, 0.0)).xyz), PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
				sky = mix(sky, land.rgb, land.a);
			}
		}
		mirror *= 1.0 - foam;
		float see_through = clear * (1.0 - mirror) * (1.0 - foam);
		float cover = 1.0 - see_through;
		body *= 1.0 + clamp(glint * 3.0, -0.45, 1.6);
		vec3 light = body * daylight * (1.0 - clear) * (1.0 - mirror) * (1.0 - foam) + sky * mirror + foam * vec3(0.8, 0.86, 0.88) * daylight;
		// A river mirrors nothing, but its waves show: a dull sheen, light crests and dark troughs.
		float sheen = (1.0 - lake) * (1.0 - foam) * (1.0 - far_share) * clamp(0.1 + 0.3 * pow(1.0 - facing, 3.0) + 1.5 * glint, 0.0, 0.7);
		light = mix(light, world_horizon_color * vec3(0.62, 0.74, 0.72) * (1.0 + glint) * cover, sheen);
		light += world_horizon_color * vec3(0.62, 0.74, 0.72) * sheen * (1.0 - cover);
		cover = mix(cover, 1.0, sheen);
		EMISSION = light / max(cover, 0.01);
		// Down at the level of the sea the sea takes over.
		ALPHA = cover * mix(smoothstep(0.02, 0.3, river_level), 1.0, lake);
		SPECULAR = 0.5 * lake * (1.0 - ruffled) * (1.0 - far_share);
	}
	FOG = world_haze_at(world_pos);
}
