shader_type spatial;
render_mode depth_draw_always, cull_disabled, shadows_disabled, ambient_light_disabled;
// The sea near the camera, on squares of water in several sizes (UnpTerrainView.set_sea) that slide
// into each other like the ground's tiles. Built to be cheap:
//   - the waves are the mesh itself and only near the camera (up to `waves_to`), on squares of 2 m
//     at the closest; the shorter waves fade out with distance as the squares grow, the long swell
//     goes on furthest, and then the surface is flat; past `far_to` water_far.gdshader takes over;
//     what fades goes by the distance, never by the square, so no square stands out from the next;
//   - no texture: the waves' own facets catch the light, as low-poly as the ground;
//   - whitecaps where the waves crest in a wind, and the sun's glint where it can be seen;
//   - looking into the water (the depth behind it) is done only where it can be seen;
//   - near a shore waves roll in, run up the beach and drain back (surf.gdshaderinc);
//   - nothing is drawn where the ground is above the sea and those waves, nor from below unless the camera is in
//     the water.
// From below the surface it is bright where you look up through it.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/rain_ripples.gdshaderinc"
#include "res://assets/shaders/water_motion.gdshaderinc"
#include "res://assets/shaders/sea.gdshaderinc"
#include "res://assets/shaders/cloud_cover.gdshaderinc"
#include "res://assets/shaders/surf.gdshaderinc"

uniform sampler2D sea_air : filter_linear, repeat_disable;   // the wind around (sea_roughness_at)

uniform float lod_range = 134.4;        // UnpTerrainView.get_sea_base_range()
uniform float waves_to = 250.0;         // distance at which the waves are flat
uniform float far_from = 300.0;         // distance over which it turns into the far sea
uniform float far_to = 600.0;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

varying vec3 world_pos;
varying vec2 flat_at;
varying float crest;          // the waves' pattern here (sea_waves), where they are drawn
varying float drawn;          // how much of the waves is drawn here: 1 close by, 0 where it is flat
varying float floor_depth;
varying float driest;         // where that is less, nothing is drawn: no wave gets there
varying vec2 slope;           // of the surface along x and z (metres per metre), for the light on it

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;
	float cell = MODEL_MATRIX[0].x;   // the mesh is in cells of this many metres
	flat_at = corner.xz + VERTEX.xz * cell;
	float blend = clamp((sea_detail_distance(flat_at) / (lod_range * cell) - 0.85) / 0.15, 0.0, 1.0);
	flat_at -= fract(VERTEX.xz * 0.5) * 2.0 * cell * blend;   // odd corners slide onto even ones
	float away = sea_detail_distance(flat_at);
	// Past the picture of the depths (5 km across, world_view.gd) the sea counts as deep: waves
	// go on everywhere out at sea, as high as in open water, and shallows that far off can't be
	// told apart anyway.
	vec2 in_depths = abs(flat_at - depth_place.xy) / depth_place.z;
	floor_depth = mix(sea_depth(flat_at), 64.0, smoothstep(0.4, 0.48, max(in_depths.x, in_depths.y)));
	vec3 shore = shore_at(flat_at);
	floor_depth = mix(floor_depth, -shore.x, shore.z);
	driest = shore.z > 0.0 && shore.y > -SURF_INLAND ? mix(0.02, -surf_run_up() - 0.3, shore.z) : 0.02;
	float height = 0.0;
	crest = 0.0;
	slope = vec2(0.0);
	float calm = 1.0 - smoothstep(0.55, 1.0, away / waves_to);
	drawn = calm;
	if (calm > 0.0) {
		// The coarsest squares there may be this far out (each level reaches lod_range times its
		// cell): the same waves on both sides of a seam between levels.
		float coarsest = max(2.0, 2.0 * away / lod_range);
		vec3 pattern = sea_waves_slope(flat_at, coarsest);
		float up = pattern.x;
		height = up * sea_strength(floor_depth) * calm;
		slope = pattern.yz * sea_strength(floor_depth) * calm;
		crest = up * calm * smoothstep(1.5, 4.0, floor_depth);   // none in the shallows, where they only run up the beach
		if (shore.z > 0.0 && shore.y < surf_from()) {
			float surf = surf_height(flat_at, shore);
			height += surf * calm;
			vec2 beside = vec2(1.5, 0.0);
			slope += (vec2(surf_height(flat_at + beside, shore_at(flat_at + beside)), surf_height(flat_at + beside.yx, shore_at(flat_at + beside.yx))) - surf) / 1.5 * calm;
		}
	}
	height += motion_height(flat_at, cell) * calm;
	world_pos = bend(flat_at, height);
	VERTEX = (world_pos - corner) / cell;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	bool in_water = world_haze.w > 0.5;
	// Under the ground (the depth map says land) or seen from below from outside the water.
	if ((!FRONT_FACING && !in_water) || (floor_depth < driest && sea_detail_distance(flat_at) < depth_place.z * 0.45)) {
		discard;
	}
	if (dry_count > 0 && in_dry_space(world_pos)) {
		discard;
	}
	float away = length(VERTEX);
	float storm = world_state.y;
	vec3 up = up_at(world_pos);
	// The waves' slope, worked out at the mesh's corners and smooth between them, so no triangle
	// of it shows on its own (the square patchwork of flat facets). The flat plane's x and z are
	// the world's near the camera, where the waves are.
	vec3 facet = normalize(up - vec3(slope.x, 0.0, slope.y));
	// Where a pixel covers more than a wave's slope can show (far off, at a flat angle, which a
	// zoomed view reaches with near water), the slopes flicker from frame to frame and the sun
	// catches them in flashes: there the surface is taken as level and rougher.
	float pixel = length(fwidth(world_pos));
	float blur = smoothstep(0.25, 1.5, pixel);
	facet = normalize(mix(facet, up, blur));
	vec2 drops = rain_ripples(flat_at, length(VERTEX));
	vec3 stirred = motion_at(flat_at, (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz, pixel);   // by what moves in it
	drops -= stirred.xy;
	vec3 world_normal = normalize(facet + vec3(drops.x, 0.0, drops.y));
	// Patches for the foam, drifting with the waves (whole turns of 4096 m in the sea's hour).
	float patches = sea_cap_patches(flat_at);
	float far_share = smoothstep(far_from, far_to, away);
	bool below = in_water && !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.08, 0.25, max(max(storm, far_share), blur));
	float rough = mix(storm, sea_roughness_at(sea_air, flat_at), far_share);
	vec2 wind_way = sea_wind_way(sea_air, flat_at);
	float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.006, 1.0);
	if (below) {
		// Straight up you look out; at a flat angle the surface mirrors the deep.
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
		// How much water is between the surface and what is behind it; far away it is all sea.
		float depth = 1000.0;
		if (far_share < 1.0) {
			vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_texture, SCREEN_UV).r, 1.0);
			depth = abs(behind.w) > 1e-12 ? max(0.0, VERTEX.z - behind.z / behind.w) : 1000.0;
		}
		float clear = exp(-mix(0.42, 0.17, world_warmth) * depth) * (1.0 - far_share);
		vec3 color = mix(sea_deep(), sea_shallow(), exp(-min(depth, floor_depth + 2.0) * 0.16)) * daylight;
		// Waves show by the light on their slopes and through their crests, not as a mirror.
		vec3 lit = normalize(world_sun_direction + up);
		color *= 1.0 + 0.5 * clamp(crest, -0.6, 1.0) + 1.1 * (dot(world_normal, lit) - dot(up, lit)) * (1.0 - far_share);
		// Foam along the shore, and whitecaps where the waves crest in a wind: a few in a breeze,
		// on every crest in a gale.
		vec3 shore = shore_at(flat_at);
		float foam = (1.0 - smoothstep(0.0, 0.5, depth + patches * 0.8)) * mix(0.6, 0.25, shore.z);
		if (shore.z > 0.0) {
			// Where waves break, and a light seam along the edge of the water as it runs up and drains.
			float over = depth * max(dot((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz, up), 0.05);   // metres of water there
			float seam = (1.0 - smoothstep(0.0, 0.06, over)) * smoothstep(0.3, 0.6, wrapped_noise(flat_at, 6144.0) * 0.6 + wrapped_noise(flat_at, 1024.0) * 0.4);
			foam = max(foam, max(surf_foam(flat_at, shore, pixel) * 0.9, seam * 0.7 * shore.z) * drawn);
		}
		// Whitecaps: on the highest crests, broken into streaks and flecks by fine patches (2 m)
		// that drift with them, soft at the edges, never whole sheets. Few at 10 m/s, on most
		// crests in a gale. Far off, where a pixel covers the streaks, they blend to their share.
		// They follow the wind where they are: more where it blows harder than at the camera, fewer
		// in a lull (the picture of the wind around, which a wind players set doesn't change, so it
		// only shifts them around the waves' own share).
		float wind_here = sea_roughness_at(sea_air, flat_at);
		float wind_camera = sea_roughness_at(sea_air, world_view.xz);
		float capping = clamp(storm * clamp(wind_here / max(wind_camera, 0.05), 0.6, 1.4), 0.0, 1.0);
		float tops = mix(0.7, 0.3, capping);
		float fine = mix(sea_foam_patches(flat_at, 2048.0), 0.5, blur);
		float caps = smoothstep(0.15, 0.45, capping) * smoothstep(tops, tops + 0.35, crest + patches * 0.45);
		caps *= smoothstep(0.4, 0.75, fine + patches * 0.3 + caps * 0.15);
		// Where the waves are no longer drawn: the flecks seen from afar, gathered in the same
		// patches, as in the far sea it turns into (sea_far).
		float flecks = drawn < 1.0 ? min(sea_specks(flat_at, pixel, rough, wind_way) * clamp(1.0 + 1.8 * patches, 0.15, 1.8), 1.0) : 0.0;
		caps = mix(flecks, caps * mix(0.6, 0.85, capping), drawn);
		foam = max(foam, caps * (1.0 - far_share));
		foam = max(foam, stirred.z * 0.85);
		// The sky in the surface: little looking down, most of it at a flat angle, so the facets
		// turned away from the eye shine pale and the ones turned toward it are dark water. That
		// is what makes waves show from afar. A grey sky in a storm, as many clouds as there are.
		vec3 eye = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
		vec3 way = reflect(-eye, world_normal);
		way = normalize(way + up * max(0.03 - dot(way, up), 0.0));   // never down into the water
		float rise = max(dot(way, up), 0.0);
		vec3 sky = mix(world_zenith_color, world_horizon_color, exp(-rise * 4.0));
		sky = mix(sky, world_horizon_color * vec3(0.72, 0.74, 0.76), smoothstep(0.2, 0.9, storm) * 0.6);
		// Heavy rain dulls it: the drops break up what it mirrors.
		float mirror = (0.03 + 0.7 * pow(1.0 - clamp(dot(world_normal, eye), 0.0, 1.0), 5.0)) * (1.0 - foam) * (1.0 - 0.35 * world_rain);
		// Rings and wakes: the side of each wave that leans away from the eye mirrors the sky, the other
		// shows the dark of the water, so they are seen in the clearest water too.
		vec2 across_view = -eye.xz / max(length(eye.xz), 0.2);
		float lean = dot(stirred.xy, across_view) * (1.0 - far_share);
		mirror = clamp(mirror + max(-lean, 0.0) * 1.1 * (1.0 - foam), 0.0, 0.85);
		clear *= 1.0 - clamp(lean * 1.6, 0.0, 0.6);
		float body = 1.0 - foam;
		float cover = 1.0 - clear * body * (1.0 - mirror);
		vec3 light = color * (1.0 - clear) * body * (1.0 - mirror) + sky * mirror + foam * vec3(0.8, 0.85, 0.87) * daylight * 1.2;
		vec3 far_sea = far_share > 0.0 ? sea_far(up, eye, flat_at, pixel, rough, patches, wind_way) : vec3(0.0);
		EMISSION = far_share >= 1.0 ? far_sea : mix(light / max(cover, 0.01), far_sea, far_share);
		// The sun (or the moon) glinting off the facets that turn it toward the eye: one path of
		// light on still water, broken into sparkles over a wider stretch on rough, none where foam
		// or clouds hide it. Further out the far sea's glitter takes over (sea_far).
		vec3 mirrored_sun = reflect(-eye, normalize(mix(world_normal, up, far_share * 0.6)));
		float sharp = mix(6000.0, 300.0, sqrt(storm));
		float glint = pow(max(dot(mirrored_sun, world_sun_direction), 0.0), sharp) * mix(1.0, 0.4, storm) * pow(sharp / 900.0, 0.25);
		// Rough water breaks it into sparkles, not whole facets; far off they blend to a sheen.
		float sparkle = smoothstep(0.62, 0.82, wrapped_noise(flat_at + world_state.x * SEA_DRIFT * vec2(3.0, -2.0), 8192.0));
		glint *= mix(1.0, mix(sparkle * 1.3, 0.5, blur), smoothstep(0.05, 0.3, storm)) * (1.0 - foam) * (1.0 - far_share) * 5.0 / max(cover, 0.05);
		glint += far_share > 0.0 ? sea_far_glint(up, eye, rough) * far_share : 0.0;
		if (glint > 0.002) {
			EMISSION += vec3(1.0, 0.94, 0.82) * glint * sun_glitter_at(flat_at);
		}
		ALPHA = mix(cover, 1.0, far_share);
		SPECULAR = 0.0;
		// Never a broken value: one pixel of it lit up the sea as a glowing spot with a black
		// middle (the glow spreading what the tonemap can't show) far off at a flat angle.
		if (!(EMISSION.r + EMISSION.g + EMISSION.b < 60.0) || !(ALPHA >= 0.0 && ALPHA <= 1.0)) {
			EMISSION = sea_far(up, eye, flat_at, pixel, rough, patches, wind_way);
			ALPHA = 1.0;
		}
	}
	FOG = world_haze_at(world_pos);
}
