shader_type spatial;
render_mode depth_draw_always, cull_disabled, shadows_disabled, ambient_light_disabled;
// The sea near the camera, on squares of water in several sizes (UnpTerrainView.set_sea) that slide
// into each other like the ground's tiles. Built to be cheap:
//   - the waves are the mesh itself and only near the camera (up to `waves_to`); further out the
//     squares are flat and few triangles, and past `far_to` water_far.gdshader takes over;
//   - no texture: the waves' own facets catch the light, as low-poly as the ground;
//   - whitecaps where the waves crest in a wind, and the sun's glint where it can be seen;
//   - looking into the water (the depth behind it) is done only where it can be seen;
//   - nothing is drawn where the ground is above the sea, nor from below unless the camera is in
//     the water.
// From below the surface it is bright where you look up through it.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/sea.gdshaderinc"

uniform float lod_range = 134.4;        // UnpTerrainView.get_sea_base_range()
uniform float waves_to = 250.0;         // distance at which the waves are flat
uniform float far_from = 300.0;         // distance over which it turns into the far sea
uniform float far_to = 600.0;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

varying vec3 world_pos;
varying vec2 flat_at;
varying float crest;          // the waves' pattern here (sea_waves), where they are drawn
varying float floor_depth;

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;
	float cell = MODEL_MATRIX[0].x;   // the mesh is in cells of this many metres
	flat_at = corner.xz + VERTEX.xz * cell;
	float blend = clamp((detail_distance(flat_at) / (lod_range * cell) - 0.85) / 0.15, 0.0, 1.0);
	flat_at -= fract(VERTEX.xz * 0.5) * 2.0 * cell * blend;   // odd corners slide onto even ones
	float away = detail_distance(flat_at);
	floor_depth = sea_depth(flat_at);
	float height = 0.0;
	crest = 0.0;
	float calm = 1.0 - smoothstep(0.7, 1.0, away / waves_to);
	if (calm > 0.0) {
		float up = sea_waves(flat_at, cell);
		height = up * sea_strength(floor_depth) * calm;
		crest = up * calm * smoothstep(1.5, 4.0, floor_depth);   // none in the shallows, where they only run up the beach
	}
	world_pos = bend(flat_at, height);
	VERTEX = (world_pos - corner) / cell;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	bool in_water = world_haze.w > 0.5;
	// Under the ground (the depth map says land) or seen from below from outside the water.
	if ((!FRONT_FACING && !in_water) || (floor_depth < 0.02 && detail_distance(flat_at) < depth_place.z * 0.45)) {
		discard;
	}
	float away = length(VERTEX);
	float storm = world_state.y;
	vec3 up = up_at(world_pos);
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = (INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz;
	facet = dot(facet, up) < 0.0 ? -facet : facet;
	// Where a pixel covers more than a wave's slope can show (far off, at a flat angle, which a
	// zoomed view reaches with near water), the slopes flicker from frame to frame and the sun
	// catches them in flashes: there the surface is taken as level and rougher.
	float pixel = length(fwidth(world_pos));
	float blur = smoothstep(0.25, 1.5, pixel);
	facet = normalize(mix(facet, up, blur));
	vec3 world_normal = facet;
	// Patches for the foam, drifting with the waves (whole turns of 4096 m in the sea's hour).
	float patches = 0.6 * wrapped_noise(flat_at + world_state.x * SEA_DRIFT * vec2(2.0, 1.0), 1024.0)
			+ 0.4 * wrapped_noise(flat_at - world_state.x * SEA_DRIFT, 256.0) - 0.5;
	float far_share = smoothstep(far_from, far_to, away);
	bool below = in_water && !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.08, 0.25, max(max(storm, far_share), blur));
	float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.01, 1.0);
	if (below) {
		// Straight up you look out; at a flat angle the surface mirrors the deep.
		float window = smoothstep(0.35, 0.75, facing);
		EMISSION = mix(world_water_color, vec3(0.75, 0.95, 0.95) * world_horizon_color, window * 0.35);
		ALPHA = 1.0 - 0.75 * window;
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
		float foam = (1.0 - smoothstep(0.0, 0.5, depth + patches * 0.8)) * 0.6;
		// The top 1% of the crests at 10 m/s, 12% in a gale (sea_waves' spread).
		float tops = mix(0.62, 0.22, storm);
		float caps = smoothstep(0.12, 0.4, storm) * smoothstep(tops, tops + 0.1, crest + patches * 0.35);
		foam = max(foam, caps * mix(0.75, 0.95, storm) * (1.0 - far_share));
		// The sky in the surface: little looking down, most of it at a flat angle, so the facets
		// turned away from the eye shine pale and the ones turned toward it are dark water. That
		// is what makes waves show from afar. A grey sky in a storm, as many clouds as there are.
		vec3 eye = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
		vec3 way = reflect(-eye, world_normal);
		way = normalize(way + up * max(0.03 - dot(way, up), 0.0));   // never down into the water
		float rise = max(dot(way, up), 0.0);
		vec3 sky = mix(world_zenith_color, world_horizon_color, exp(-rise * 4.0));
		sky = mix(sky, world_horizon_color * vec3(0.72, 0.74, 0.76), smoothstep(0.2, 0.9, storm) * 0.6);
		float mirror = (0.02 + 0.6 * pow(1.0 - clamp(dot(world_normal, eye), 0.0, 1.0), 5.0)) * (1.0 - foam);
		float body = 1.0 - foam;
		float cover = 1.0 - clear * body * (1.0 - mirror);
		vec3 light = color * (1.0 - clear) * body * (1.0 - mirror) + sky * mirror + foam * vec3(0.8, 0.85, 0.87) * daylight * 1.2;
		vec3 far_sea = sea_light(up, flat_at);
		if (far_share > 0.0) {
			far_sea = mix(far_sea, sea_foam(up), sea_specks(flat_at, pixel, mix(storm, sea_roughness_at(flat_at), far_share)));
		}
		EMISSION = mix(light / max(cover, 0.01), far_sea, far_share);
		// The sun (or the moon) glinting off the facets that turn it toward the eye: one path of
		// light on still water, broken into sparkles on rough, none where foam or clouds hide it.
		vec3 mirrored_sun = reflect(-eye, normalize(mix(world_normal, up, far_share * 0.6)));
		float sharp = mix(6000.0, 900.0, sqrt(storm));
		float glint = pow(max(dot(mirrored_sun, world_sun_direction), 0.0), sharp) * mix(1.0, 0.4, storm) * pow(sharp / 900.0, 0.25);
		// Rough water breaks it into sparkles, not whole facets; far off they blend to a sheen.
		float sparkle = smoothstep(0.62, 0.82, wrapped_noise(flat_at + world_state.x * SEA_DRIFT * vec2(3.0, -2.0), 8192.0));
		glint *= mix(1.0, mix(sparkle * 1.3, 0.5, blur), smoothstep(0.05, 0.3, storm));
		EMISSION += vec3(1.0, 0.94, 0.82) * glint * world_state.w * (1.0 - foam) * 5.0 / max(mix(cover, 1.0, far_share), 0.05);
		ALPHA = mix(cover, 1.0, far_share);
		SPECULAR = 0.0;
	}
	FOG = world_haze_at(world_pos);
}
