shader_type spatial;
render_mode cull_back;
// The ground. Tiles of several detail levels (src/core/worldgen/terrain_chunk.h) slide into each
// other with distance; every triangle is shaded flat and has one colour of its own. What the ground is made of comes per vertex:
// CUSTOM0 = height in the next level, cell width, how wooded it is (below 0: mud by water), where cliffs end at the top; CUSTOM1 = rock, desert, arctic, cliff;
// CUSTOM2.r = rainforest, .g = built on: streets, yards and floors, from afar all of a town. Beaches and snow caps follow from the height.
// Texture scales are multiples of 1/4096, so moving the scene's origin in 4096 m steps
// (WorldView) never shows.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/net_picture.gdshaderinc"
#include "res://assets/shaders/surf.gdshaderinc"

uniform float lod_range = 268.8;   // UnpTerrainView.get_base_range()
uniform vec3 grass_color : source_color = vec3(0.2, 0.31, 0.12);
uniform vec3 grass_dry_color : source_color = vec3(0.39, 0.39, 0.18);
uniform vec3 forest_floor_color : source_color = vec3(0.25, 0.23, 0.13);   // old leaves and needles
uniform vec3 forest_color : source_color = vec3(0.13, 0.21, 0.09);         // woods from afar
uniform vec2 tree_reach = vec2(2600.0, 3000.0);   // Forests: single trees are drawn up to here
uniform float tree_shadow_reach = 160.0;          // and throw shadows up to here (tree_far.gdshader)
uniform vec3 sand_color : source_color = vec3(0.7, 0.62, 0.45);
uniform vec3 seabed_color : source_color = vec3(0.36, 0.38, 0.32);
uniform vec3 trodden_color : source_color = vec3(0.41, 0.35, 0.25);   // where people built: packed earth and gravel
uniform vec3 mud_color : source_color = vec3(0.4, 0.36, 0.28);
uniform vec3 cold_mud_color : source_color = vec3(0.6, 0.68, 0.74);   // ice and ground rock
uniform vec3 desert_color : source_color = vec3(0.76, 0.56, 0.34);
uniform vec3 rainforest_color : source_color = vec3(0.1, 0.17, 0.06);           // moss and seedlings
uniform vec3 rainforest_soil_color : source_color = vec3(0.2, 0.125, 0.07);    // dark, wet loam and rotting leaves
uniform vec3 rainforest_floor_color : source_color = vec3(0.17, 0.125, 0.07);    // loam under the trees
uniform vec3 rainforest_canopy_color : source_color = vec3(0.06, 0.15, 0.05);   // rainforest from afar
uniform vec3 snow_color : source_color = vec3(0.79, 0.83, 0.88);
uniform vec3 ice_color : source_color = vec3(0.62, 0.71, 0.79);
uniform vec3 ice_wall_color : source_color = vec3(0.36, 0.55, 0.66);   // deep in ice cliffs and crevasses
uniform vec3 rock_color : source_color = vec3(0.4, 0.38, 0.36);
uniform vec3 rock_dark_color : source_color = vec3(0.23, 0.23, 0.24);
uniform vec3 desert_rock_color : source_color = vec3(0.55, 0.36, 0.24);
// Footprints and scrapes near the player (Tracks): depth 0..1 in a picture that wraps around
// every `track_size` metres, kept around `track_centre` (flat place, wrapped every 4096 m).
uniform sampler2D track_map : filter_linear, repeat_enable;
uniform sampler2D track_map_near : filter_linear, repeat_enable;   // the same, finer, close around
uniform sampler2D track_map_far : filter_linear, repeat_enable;    // and coarser, for the trail behind
uniform float track_size = 64.0;
uniform float track_size_far = 256.0;
uniform float track_size_near = 16.0;
uniform vec2 track_centre = vec2(1e9);
const float TRACK_DEPTH = 0.17;       // metres a full print seems to go down, by its light and shadow
const float TRACK_PARALLAX = 0.034;   // and by its parallax: more would push its far end out of sight
const float TRACK_RIM = 0.38;         // how high the rim of pushed-aside sand or snow stands, as a share
// Height of the surface from the track map (red: down in a print, green: up on its rim).
// Depth down, rim up; a rim that lands inside another print (two prints overlapping) is pressed
// flat again instead of making a ridge across its floor.
#define TRACK_HEIGHT(t) (-(t).x + (t).y * TRACK_RIM * (1.0 - smoothstep(0.03, 0.3, (t).x)))
// The tracks at a flat place: from the fine map close by (`close_by` 1), from the coarse one further off.
vec3 tracks_at(vec2 at, float close_by) {
	vec3 found = vec3(0.0);
	if (close_by < 1.0) {
		found = textureLod(track_map, at / track_size, 0.0).rgb;
	}
	if (close_by > 0.0) {
		found = mix(found, textureLod(track_map_near, at / track_size_near, 0.0).rgb, close_by);
	}
	return found;
}
uniform sampler2D detail_noise : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 volcanoes[4];        // the nearest (Volcanoes): crater middle on the flat plane (x, z), crater radius, radius (m)
uniform int volcano_count = 0;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;   // darker and glossier while it rains
// Low quality (world_quality 0): no light on the sea floor, no prints, no grain in sand and snow.
// Above that the light on the sea floor reaches further each step.

varying vec3 world_pos;     // bent around the planet
varying vec2 flat_at;       // the same place on the flat plane
varying float real_height;  // above the sea
varying flat vec4 materials;
varying flat float rainforest;
varying flat float wooded;       // share of the ground under trees (forest.h: forest_cover)
varying flat float cell;    // metres: width of the triangles here
varying float coarser;       // 0..1: how far they have turned into the next level's, twice as wide
varying float crest;        // metres above the sea: the edge of the land above a cliff here
varying float muddy;        // the bed and banks of rivers and lakes
varying float built;

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;   // tiles are only moved, never turned
	flat_at = corner.xz + VERTEX.xz;
	cell = CUSTOM0.y;
	float range = lod_range * cell;
	float blend = clamp((detail_distance(flat_at) / range - 0.85) / 0.15, 0.0, 1.0);
	coarser = blend;
	real_height = mix(VERTEX.y, CUSTOM0.x, blend);
	world_pos = bend(flat_at, seen_height(real_height));
	VERTEX = world_pos - corner;
	NORMAL = vec3(0.0, 1.0, 0.0);
	materials = CUSTOM1;
	rainforest = CUSTOM2.r;
	built = CUSTOM2.g;
	wooded = max(CUSTOM0.z, 0.0);
	muddy = max(-CUSTOM0.z, 0.0);
	crest = max(CUSTOM0.w, 40.0);
}

float noise_at(vec2 at, vec2 along_x, vec2 along_y, float scale) {
	return textureGrad(detail_noise, at * scale, along_x * scale, along_y * scale).r;
}

// The middle of the triangle that covers a place, of triangles `wide` metres wide.
vec2 facet_middle(vec2 at, float wide) {
	vec2 corner = floor(at / wide);
	vec2 in_it = at / wide - corner;
	return (corner + (in_it.x >= in_it.y ? vec2(0.667, 0.333) : vec2(0.333, 0.667))) * wide;
}

// 0..1, each triangle its own.
float facet_tone(vec2 middle, float wide) {
	float across = max(4096.0 / wide, 1.0) * 2.0;
	return wrapped_hash(ivec2(mod(floor(middle * vec2(2.0, 1.0) / wide), across)));
}

// Which layer of rock this is, counted from the edge of the land above: about twenty from there down
// to the sea. They rise and fall with that edge and grow thicker under higher ground, wander a little
// on their own, and here and there a fault has shifted them.
float rock_layer() {
	float thick = 12.0 * clamp(crest / 240.0, 0.35, 1.0);
	float wander = textureLod(detail_noise, flat_at / 2048.0, 2.0).r - 0.5;
	float small = textureLod(detail_noise, flat_at.yx / 512.0, 1.0).r - 0.5;
	float fault = smoothstep(0.55, 0.56, textureLod(detail_noise, flat_at * 3.0 / 4096.0 + 0.37, 2.0).r);
	return (real_height - crest) / thick + 5.0 * wander + 1.6 * small + 1.5 * fault;
}

// A layer's own tone 0..1 (x) and how near its lower edge this is (y), softened over `pixel` layers.
vec2 layer_at(float layer, float pixel) {
	// Some are thick, some thin.
	layer += 0.3 * sin(layer * 2.1) + 0.2 * sin(layer * 0.77 + 1.0);
	float number = floor(layer);
	float in_it = layer - number;
	ivec2 here = ivec2(int(number) + 4096, 5);
	float tone = wrapped_hash(here);
	float below = wrapped_hash(here - ivec2(1, 0));
	float soft = clamp(pixel, 0.06, 0.5);
	tone = mix(mix(below, tone, 0.5), tone, smoothstep(0.0, soft, in_it));
	// A dark seam at the foot of the layer, fading upward into it.
	float seam = max(1.0 - smoothstep(0.03, 0.03 + soft, in_it), 0.35 * (1.0 - smoothstep(0.0, 0.12 + soft, 1.0 - in_it)));
	float plain = smoothstep(0.35, 1.2, pixel);
	return vec2(mix(tone, 0.5, plain), seam * (1.0 - plain));
}

// Rock laid down in layers, each of its own colour with a dark seam under it, and stains where
// water runs down. Close up the layers differ plainly; from a little way off they blend into one
// another, so that only the seams are made out, and further still not even those.
// `side` = metres along the face, `side_x` and `side_y` how much that changes per pixel.
vec3 strata(float layer, float region, float fine, float desert, float side, float side_x, float side_y) {
	float per_pixel = fwidth(layer);
	vec2 bed = layer_at(layer, per_pixel);
	float blend = smoothstep(0.015, 0.2, per_pixel);   // layers per pixel: from about 10 m away on a 12 m layer
	float tone = 0.5 + (0.35 - 0.22 * blend) * (2.0 * bed.x - 1.0);
	vec3 greystone = mix(vec3(0.13, 0.125, 0.12), vec3(0.3, 0.285, 0.265), tone);
	vec3 sandstone = mix(vec3(0.14, 0.075, 0.05), vec3(0.33, 0.19, 0.125), tone);
	float reddish = smoothstep(0.6, 0.9, fract(bed.x * 7.3)) * (1.0 - blend);
	vec3 color = mix(greystone, sandstone, clamp(reddish * 0.45 + desert + 0.5 * smoothstep(0.5, 0.7, region), 0.0, 1.0));
	color = mix(color, color * vec3(1.45, 1.05, 0.8), desert);   // mesas glow red
	color *= 1.0 - (0.5 - 0.25 * blend) * bed.y;   // the darker seam between one layer and the next
	float stain = noise_at(vec2(side * 2.5, real_height * 0.35), vec2(side_x * 2.5, 0.0), vec2(side_y * 2.5, 0.0), 1.0 / 160.0);
	color *= 1.0 - 0.26 * smoothstep(0.52, 0.72, stain) + 0.12 * smoothstep(0.45, 0.25, stain);
	return color * (0.78 + 0.3 * fine);
}

// How far the rock of a face stands out, in metres: water has cut grooves down it, hard layers stay
// behind as ribs, and all of it is rough. `at` = metres along the face and up it.
float face_relief(vec2 at, float layer, float pixel) {
	float grooves = textureLod(detail_noise, vec2(at.x, at.y * 0.3) / 340.0, log2(max(pixel * 512.0 / 340.0, 2.0))).r;
	float rough = textureLod(detail_noise, vec2(at.x * 0.7, at.y) / 23.0, log2(max(pixel * 512.0 / 23.0, 1.0))).r;
	vec2 bed = layer_at(layer, 0.12 * pixel);
	return smoothstep(0.3, 0.48, grooves) * 5.0 + bed.x * 1.6 - bed.y * 0.8 + rough * 1.2;
}

// A net of bright lines where the cells of moving points meet (F2 - F1 of a Worley pattern):
// `cells` across 4096 m (a whole number, so it repeats where the scene's moves do).
float caustic_cells(vec2 at, float cells, float t) {
	vec2 p = at * (cells / 4096.0);
	vec2 i = floor(p);
	vec2 f = p - i;
	float first = 9.0;
	float second = 9.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 o = vec2(float(x), float(y));
			ivec2 c = ivec2(mod(i + o, cells));
			float h = wrapped_hash(c);
			float g = wrapped_hash(c + ivec2(7, 13));
			vec2 point = o + 0.5 + 0.4 * vec2(sin(t * (0.6 + 0.5 * h) + h * 40.0), cos(t * (0.5 + 0.5 * g) + g * 40.0));
			float d = length(point - f);
			second = d < first ? first : min(second, d);
			first = min(first, d);
		}
	}
	return 1.0 - smoothstep(0.0, 0.13, second - first);
}

// Light that the waves gather on the sea floor: a net of bright lines, bent about so no two
// cells are alike, finer lines over coarser ones, and gathered where the waves overhead gather
// the light (sea_light_patches, the same patches godrays come from): it merges into bright
// clumps, breaks into clear stretches and drifts, and never shows the same pattern twice.
float caustics(vec2 at, float below) {
	float t = world_state.x;
	vec2 bent = at + (vec2(wrapped_noise(at, 512.0), wrapped_noise(at + 97.0, 512.0)) - 0.5) * 5.0;   // 8 m swirls
	float coarse = caustic_cells(bent, 1600.0, t * 0.8);    // 2.6 m
	float fine = caustic_cells(bent * 1.0 + 31.0, 3413.0, t * 1.1);   // 1.2 m
	float vary = wrapped_noise(bent, 1024.0);   // 4 m: lines bright in some stretches, faint in others
	float net = max(coarse * (0.35 + vary), fine * 0.6 * (1.15 - vary));
	vec3 sun = sun_in_water();
	vec2 above = at + vec2(sun.x, sun.z) * (below / max(sun.y, 0.2));   // where its light came in
	float gathered = sea_light_patches(above);
	float clumps = smoothstep(0.3, 0.72, wrapped_noise(above + vec2(1.0, -1.0) * SEA_DRIFT * t, 160.0));   // 25 m
	return net * mix(0.15, 1.9, gathered) * mix(0.1, 1.0, clumps) - 0.05;
}

// x: how much of a volcano's black rock is here (its upper slopes and crater), 0..1; y: how far
// into a crater, 0 at the rim, 1 a little way in. `wobble` 0..1 makes the edge uneven.
vec2 volcanic(vec2 at, float wobble) {
	vec2 found = vec2(0.0);
	for (int i = 0; i < volcano_count; i++) {
		vec4 v = volcanoes[i];
		float r = length(at - v.xy);
		found.x = max(found.x, 1.0 - smoothstep(0.4, 0.7, r / v.w + 0.2 * (wobble - 0.5)));
		found.y = max(found.y, 1.0 - smoothstep(0.7, 0.98, r / v.z));
	}
	return found;
}

// The nearest volcano (as in `volcanoes`), by how far out on it a place is.
vec4 nearest_volcano(vec2 at) {
	vec4 best = volcanoes[0];
	for (int i = 1; i < volcano_count; i++) {
		if (length(at - volcanoes[i].xy) / volcanoes[i].w < length(at - best.xy) / best.w) {
			best = volcanoes[i];
		}
	}
	return best;
}

// Long, thin cracks running down a volcano from its crater, 0..1: lines in noise that is stretched
// along the way down (out from the middle), and only some of them. Round the volcano the noise
// repeats a whole number of times, so there is no seam.
float volcano_cracks(vec2 at, vec2 along_x, vec2 along_y, vec4 v) {
	vec2 d = at - v.xy;
	float r = max(length(d), 1.0);
	float turns = max(8.0, round(6.2831853 * v.z / 110.0));   // a crack about every 110 m round the rim
	vec2 uv = vec2((atan(d.y, d.x) / 6.2831853 + 0.5) * turns, r / 1000.0);
	// By hand: the angle jumps once round, its rate of change doesn't.
	vec2 round_way = vec2(-d.y, d.x) / (r * r * 6.2831853) * turns;
	vec2 out_way = d / (r * 1000.0);
	vec2 uv_x = vec2(dot(round_way, along_x), dot(out_way, along_x));
	vec2 uv_y = vec2(dot(round_way, along_y), dot(out_way, along_y));
	float n = textureGrad(detail_noise, uv, uv_x, uv_y).r;
	float width = max(length(vec2(dFdx(n), dFdy(n))), 0.004);
	float line = 1.0 - smoothstep(0.4 * width, 1.6 * width, abs(n - 0.5));
	// Which of them are there: in long stretches, not everywhere.
	vec2 sparse = uv * vec2(0.37, 0.6) + vec2(0.0, 7.3);
	float kept = smoothstep(0.5, 0.62, textureGrad(detail_noise, sparse, uv_x * vec2(0.37, 0.6), uv_y * vec2(0.37, 0.6)).r);
	return line * kept;
}

void fragment() {
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = dot(facet, VIEW) < 0.0 ? -facet : facet;
	vec3 world_facet = (INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz;
	// Gentle ground gets a little more relief than it has, so its triangles read as such.
	vec3 upright = up_at(world_pos);
	float up = clamp(dot(world_facet, upright), 0.0, 1.0);
	vec3 aside = world_facet - upright * up;
	float exaggerate = mix(2.6, 1.0, smoothstep(0.03, 0.3, length(aside)));
	NORMAL = normalize((VIEW_MATRIX * vec4(upright * up + aside * exaggerate, 0.0)).xyz);
	AO = sky_share(world_facet, upright);

	// Each pattern fades before it is seen to repeat. Far away the ground has one plain colour per
	// place and nothing is looked up.
	float away = length(VERTEX);
	vec2 along_x = dFdx(flat_at);
	vec2 along_y = dFdy(flat_at);
	// What colours the ground is looked up at the middle of its triangle.
	vec2 middle = facet_middle(flat_at, cell);
	vec2 middle_too = coarser > 0.0 ? facet_middle(flat_at, cell * 2.0) : middle;
	float tone = mix(facet_tone(middle, cell), facet_tone(middle_too, cell * 2.0), coarser) - 0.5;
	// Plainer where a triangle is hardly larger than a pixel, so nothing flickers.
	tone *= 1.0 - smoothstep(0.1, 0.45, max(length(along_x), length(along_y)) / cell);
	vec2 spot = mix(middle, middle_too, coarser);
	float facet_height = real_height - dot(world_facet.xz, spot - flat_at) / max(world_facet.y, 0.3);
	float region = 0.5;
	float large = 0.5;
	float fine = 0.5;
	if (away < 60000.0) {
		region = mix(noise_at(spot, along_x, along_y, 1.0 / 4096.0), 0.5, smoothstep(15000.0, 60000.0, away));
	}
	float field = region;
	if (away < 9000.0) {
		field = mix(noise_at(spot.yx, along_x.yx, along_y.yx, 5.0 / 4096.0), region, smoothstep(2000.0, 9000.0, away));
	}
	if (away < 900.0) {
		large = mix(noise_at(spot, along_x, along_y, 1.0 / 64.0), 0.5, smoothstep(150.0, 900.0, away));
		fine = mix(noise_at(flat_at, along_x, along_y, 13.0 / 64.0), noise_at(flat_at, along_x, along_y, 88.0 / 64.0), 0.45);
		fine = mix(fine, 0.5, smoothstep(400.0, 900.0, away));
	}
	fine = 0.5 + (fine - 0.5) * 0.3 + tone * 0.4;
	float broad = mix(mix(region, field, 0.5), large, 0.2);

	float desert = materials.g;
	float arctic = materials.b;
	// Volcanoes: black rock that no snow stays on, warm as it is.
	vec2 volcano = volcano_count > 0 ? volcanic(flat_at, broad) : vec2(0.0);
	float black = volcano.x;
	arctic *= 1.0 - black;
	desert *= 1.0 - black;
	vec3 color = grass_in_season(mix(grass_color, grass_dry_color, smoothstep(0.35, 0.7, broad)), broad) * (0.8 + 0.4 * fine);
	color = mix(color, desert_color * (0.88 + 0.12 * broad + 0.12 * fine), desert);
	// Rainforest: dark loam, with patches of moss and seedlings.
	float lush = rainforest * (1.0 - black);
	vec3 rainforest_ground = mix(rainforest_color * (0.8 + 0.45 * fine), rainforest_soil_color * (0.85 + 0.3 * fine), 0.35 + 0.6 * smoothstep(0.42, 0.62, 0.55 * large + 0.45 * field));
	color = mix(color, rainforest_ground, lush);
	color = mix(color, mix(snow_color, ice_color, smoothstep(0.55, 0.8, large)) * (0.94 + 0.08 * fine), arctic);
	// Ground is matte: soil, grass and sand hardly mirror anything. Patches differ a little.
	float roughness = mix(mix(0.97, 0.88, lush), 0.82, arctic) - 0.05 * fine;

	// Under trees; and instead of them, where they are too far away to be drawn.
	float woods = smoothstep(0.1, 0.6, wooded) * (1.0 - desert);
	color = mix(color, mix(forest_floor_color, rainforest_floor_color, lush) * (0.75 + 0.5 * fine), woods * 0.6 * (1.0 - arctic));
	color = mix(color, mix(forest_color, rainforest_canopy_color, lush) * (0.75 + 0.5 * broad), wooded * 0.9 * (1.0 - desert) * smoothstep(tree_reach.x, tree_reach.y, away));
	// Beyond where trees throw shadows, the shade of their crowns on the ground under the woods.
	color *= 1.0 - 0.4 * woods * smoothstep(tree_shadow_reach * 0.8, tree_shadow_reach, away) * (1.0 - smoothstep(tree_reach.x, tree_reach.y, away));

	// Around what people built the ground is trodden bare, in patches.
	float trodden = smoothstep(0.25, 0.9, built + 0.5 * (large - 0.5) + 0.25 * (fine - 0.5)) * (1.0 - 0.75 * arctic);
	color = mix(color, mix(trodden_color, desert_color * 0.86, desert) * (0.78 + 0.4 * fine), 0.72 * trodden);

	// Beaches, then the sea floor.
	float sand = (1.0 - smoothstep(2.2, 4.2, facet_height + 2.5 * (large - 0.5))) * (1.0 - materials.a) * (1.0 - 0.8 * arctic) * (1.0 - smoothstep(0.3, 0.9, muddy));
	vec3 shore = mix(sand_color, seabed_color, smoothstep(-2.0, -25.0, real_height)) * (0.92 + 0.14 * fine);
	// Dark where it is wet: all of it under water, and as far up as waves have just been. (From
	// further away, about as far as they reach.)
	float washed = 1.0 - smoothstep(-0.2, 0.7, real_height);
	if (sand > 0.0 && real_height < 1.5) {
		vec3 known = shore_at(flat_at);
		if (known.z > 0.0) {
			washed = mix(washed, surf_wet(flat_at, real_height, known), known.z);
		}
	}
	shore *= mix(1.0, 0.62, washed);
	roughness = mix(roughness, 0.4, sand * washed * washed * smoothstep(-0.05, 0.02, real_height));
	color = mix(color, shore, sand);

	// Beds and banks of rivers and lakes: mud, icy in the cold; sand takes over toward the sea.
	float mud = smoothstep(0.1, 0.65, muddy + 0.35 * (large - 0.5)) * (1.0 - sand);
	color = mix(color, mix(mud_color, cold_mud_color, arctic) * (0.72 + 0.35 * fine + 0.15 * large), mud);
	roughness = mix(roughness, 0.7, mud);

	float rock = max(materials.r, 1.0 - smoothstep(0.55, 0.75, up));
	rock *= 1.0 - 0.6 * smoothstep(0.86, 0.97, up) * (1.0 - materials.a);
	vec3 stone = mix(rock_dark_color, mix(rock_color, desert_rock_color, desert), fine) * (0.85 + 0.3 * broad);
	// Layers show only where the rock is cut open in a cliff: at a sheer coast, and inland where
	// rock stands nearly upright. A mountain's slopes, however steep, are plain rock.
	float face = max(materials.a * (1.0 - smoothstep(0.5, 0.75, up)), materials.r * (1.0 - smoothstep(0.2, 0.3, up)));
	if (face > 0.01) {
		bool by_z = abs(world_facet.x) > abs(world_facet.z);
		float side = by_z ? flat_at.y : flat_at.x;
		float side_x = by_z ? along_x.y : along_x.x;
		float side_y = by_z ? along_y.y : along_y.x;
		float pixel = max(fwidth(real_height), abs(side_x) + abs(side_y));
		float layer = rock_layer();
		vec3 rock_face = strata(layer, region, fine, desert, side, side_x, side_y);
		if (pixel < 12.0) {
			float apart = max(pixel, 0.6);
			float more = apart / (12.0 * clamp(crest / 240.0, 0.35, 1.0));   // layers
			float out_here = face_relief(vec2(side, real_height), layer, pixel);
			vec2 lean = out_here - vec2(face_relief(vec2(side + apart, real_height), layer, pixel), face_relief(vec2(side, real_height + apart), layer + more, pixel));
			lean = clamp(lean / apart * 0.6, -0.6, 0.6) * (1.0 - smoothstep(4.0, 12.0, pixel)) * face;
			vec3 sideways = by_z ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
			NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(sideways * lean.x + upright * lean.y, 0.0)).xyz);
			rock_face *= mix(1.0, mix(0.62, 1.08, smoothstep(1.5, 7.0, out_here)), 1.0 - smoothstep(4.0, 12.0, pixel));
		}
		stone = mix(stone, rock_face, face);
	}
	// Steep arctic ground that isn't rock is ice: ice-shelf cliffs and crevasse walls. Craggy
	// (the face relief above) and blue-white, darker and bluer in the hollows.
	float ice = arctic * (1.0 - smoothstep(0.05, 0.3, materials.r));
	stone = mix(stone, mix(ice_wall_color, ice_color * 1.08, smoothstep(0.25, 0.85, fine * 0.7 + broad * 0.3)) * (0.82 + 0.3 * broad), ice);
	color = mix(color, stone, rock);
	roughness = mix(roughness, mix(0.92, 0.45, ice), rock);
	// A lake that is frozen over: cloudy ice, only the top of it clear, with pale cracks.
	float lake_ice = smoothstep(0.75, 0.95, materials.a) * smoothstep(0.75, 0.95, arctic) * (1.0 - materials.r) * smoothstep(0.96, 0.985, up);
	if (lake_ice > 0.0) {
		float crack = 1.0 - smoothstep(0.0, 0.035, abs(large - 0.5 + 0.12 * (fine - 0.5)));
		vec3 sheet = mix(ice_wall_color * 0.9, ice_color, smoothstep(0.3, 0.7, 0.6 * field + 0.4 * large)) * (0.9 + 0.2 * fine);
		sheet = mix(sheet, snow_color, 0.55 * crack * (1.0 - smoothstep(60.0, 500.0, away)) + 0.5 * smoothstep(0.56, 0.7, region * 0.5 + large * 0.5));
		color = mix(color, sheet, lake_ice);
		roughness = mix(roughness, 0.16 + 0.3 * crack, lake_ice);
	}

	// Snow stays on high ground that isn't too steep, and on arctic rock.
	float snow_line = 900.0 + 500.0 * (region - 0.5) + 4000.0 * desert;
	// Seen from afar it thins out gradually instead of triangle by triangle.
	float soft = 0.14 * smoothstep(300.0, 3000.0, away);
	float snow = max(smoothstep(snow_line, snow_line + 250.0, facet_height), arctic * rock * (1.0 - ice)) * smoothstep(0.62 - soft, 0.8 + soft * 0.8, up);
	snow *= 1.0 - 0.85 * materials.a * smoothstep(0.97, 0.9, up);
	snow *= 1.0 - black;
	color = mix(color, snow_color, snow);

	// Light that the waves gather on the sea floor.
	float caustics_reach = world_quality < 0.5 ? 0.0 : 40.0 + 40.0 * world_quality;
	if (real_height < -0.3 && away < caustics_reach) {
		color *= 1.0 + caustics(flat_at, -real_height) * smoothstep(-0.3, -2.0, real_height) * (1.0 - smoothstep(8.0, 30.0, -real_height))
				* (1.0 - smoothstep(caustics_reach * 0.5, caustics_reach, away)) * world_state.w * up;
	}

	// Sand and snow up close: a fine grain, and prints lit like dents with a pushed-up rim, the
	// shadow of their sunward edge in them, and a touch of parallax so they look as deep as they are.
	// Loose ground takes prints up to where it turns to rock (about 40 degrees); snow on rock too.
	float loose = max(max(max(desert, arctic), max(0.8 * mud, sand)) * (1.0 - rock) * (1.0 - lake_ice), snow) * smoothstep(0.6, 0.78, up);
	// Grass takes faint ones: pressed-down, darker, hardly any dent.
	float grassy = max(1.0 - desert - arctic, 0.0) * (1.0 - rock) * (1.0 - snow) * smoothstep(0.6, 0.78, up);
	float marks = max(loose, grassy * 0.35);
	// Bare rock: only scratches (blue in the track map), from blocks hitting it.
	float stony = rock * (1.0 - snow);
	bool close_detail = world_quality > 0.5;
	if (close_detail && loose > 0.05 && away < 30.0) {
		float grain = mix(noise_at(flat_at, along_x, along_y, 1.0 / 24.0), noise_at(flat_at.yx, along_x.yx, along_y.yx, 1.0 / 7.0), 0.5) - 0.5;   // 5 and 1.4 cm
		color *= 1.0 + grain * 0.2 * loose * (1.0 - smoothstep(12.0, 30.0, away));
	}
	vec2 from_centre = mod(flat_at - track_centre + 2048.0, 4096.0) - 2048.0;
	float track_reach = track_size * 0.46;
	float track_far = track_size_far * 0.46;
	float track_out = max(abs(from_centre.x), abs(from_centre.y));
	if (close_detail && track_out > track_reach * 0.6 && track_out < track_far && away < track_far * 1.4) {
		// Far behind, a trail is only a darker line.
		float trail = textureLod(track_map_far, flat_at / track_size_far, 0.0).r;
		color *= 1.0 - 0.45 * min(trail * 1.5, 1.0) * max(marks, grassy * 0.8) * smoothstep(track_reach * 0.6, track_reach, track_out) * (1.0 - smoothstep(track_far * 0.6, track_far, track_out));
	}
	if (close_detail && max(marks, stony) > 0.05 && track_out < track_reach && away < track_reach * 1.4) {
		// On the ground's own slope: how far along it one goes east and south, and its way out.
		vec3 out_of = normalize(world_facet);
		vec3 east = normalize(cross(upright, vec3(0.0, 0.0, 1.0)));
		vec3 south = cross(east, upright);
		vec3 along_east = normalize(east - upright * dot(east, out_of) / max(dot(upright, out_of), 0.2));
		vec3 along_south = normalize(south - upright * dot(south, out_of) / max(dot(upright, out_of), 0.2));
		float out_there = track_out;
		float edge_fade = 1.0 - smoothstep(track_reach * 0.6, track_reach, out_there);
		float close_by = 1.0 - smoothstep(track_size_near * 0.32, track_size_near * 0.42, out_there);
		float fade = edge_fade * marks;
		vec2 at = flat_at;
		vec3 found = tracks_at(at, close_by);
		vec2 here = found.rg;
		color = mix(color, color * 1.25 + vec3(0.05), found.b * stony * edge_fade * 0.8);   // scratched rock
		if (here.r + here.g > 0.004 && marks > 0.05) {
			// Parallax: the floor of a print shows a little further from the eye than its rim.
			vec3 eye = normalize(world_view.xyz - world_pos);
			vec3 eye_along = eye - out_of * dot(eye, out_of);
			// Pixels of the map; the fine one is read a little softer than it is.
			float metres = mix(track_size, track_size_near * 1.4, close_by) / float(textureSize(track_map, 0).x);
			// Shifted by a softened depth: a hard step at the print's side would tear its wall.
			float apart = metres * 1.5;
			float soft_depth = 0.25 * (tracks_at(at + vec2(apart, 0.0), close_by).r + tracks_at(at - vec2(apart, 0.0), close_by).r
					+ tracks_at(at + vec2(0.0, apart), close_by).r + tracks_at(at - vec2(0.0, apart), close_by).r);
			at -= vec2(dot(eye_along, east), dot(eye_along, south)) / max(dot(eye, out_of), 0.5) * TRACK_PARALLAX * min(soft_depth, 1.0) * fade;
			here = tracks_at(at, close_by).rg;
			float h = TRACK_HEIGHT(here);
			vec2 slope = vec2(TRACK_HEIGHT(tracks_at(at + vec2(metres, 0.0), close_by).rg) - TRACK_HEIGHT(tracks_at(at - vec2(metres, 0.0), close_by).rg),
					TRACK_HEIGHT(tracks_at(at + vec2(0.0, metres), close_by).rg) - TRACK_HEIGHT(tracks_at(at - vec2(0.0, metres), close_by).rg));
			slope *= TRACK_DEPTH / (2.0 * metres) * fade;
			slope = slope / (1.0 + 0.5 * length(slope));   // walls lean, they never stand on end
			vec3 dented = normalize(out_of - (along_east * slope.x + along_south * slope.y) * 1.5);
			NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(dented - out_of, 0.0)).xyz);
			// Toward the sun the surface stands higher: its shadow falls into the print.
			vec3 sun = world_sun_direction;
			vec3 sun_along = sun - out_of * dot(sun, out_of);
			vec2 sun_flat = vec2(dot(sun_along, east), dot(sun_along, south));
			float rise = max(dot(sun, out_of), 0.05);
			vec2 toward = sun_flat / max(length(sun_flat), 0.001) * min(TRACK_DEPTH * max(here.r, 0.2) / rise, 0.12);
			float there = max(TRACK_HEIGHT(tracks_at(at + toward, close_by).rg), TRACK_HEIGHT(tracks_at(at + toward * 0.45, close_by).rg) - 0.3);
			float shade = smoothstep(0.03, 0.3, (there - h) * fade) * world_state.w;
			float deep = min(here.r, 1.0) * fade;
			// Down in a print less of the sky reaches it (strongest at its walls, where it is steepest).
			float hollow = deep * (0.7 + 0.3 * min(length(slope) * 2.0, 1.0));
			color *= (1.0 - 0.3 * hollow) * (1.0 - 0.6 * shade) * (1.0 + 0.12 * here.g * fade);
			color *= 1.0 - 0.45 * min(here.r, 1.0) * edge_fade * grassy;   // trodden grass is darker
			color = mix(color, color * vec3(0.84, 0.91, 1.1), snow * deep * 0.6);   // blue in the snow's dents
		}
	}

	// From high up the ground turns into the map's picture, which takes over altogether higher still.
	float as_picture = smoothstep(50000.0, 130000.0, world_view.w);
	if (as_picture > 0.0) {
		color = mix(color, ground_picture(flat_at, max(length(along_x), length(along_y))).rgb, as_picture);
		NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(upright, 0.0)).xyz, as_picture));
		roughness = mix(roughness, 1.0, as_picture);
	}

	float wet = wetness * (1.0 - max(arctic, snow));
	// Volcanoes: black rock split by long cracks down from the crater; in the crater, here and there
	// red-hot magma glows in them. (Last, so nothing on top of it lightens the rock.)
	vec3 magma = vec3(0.0);
	if (black > 0.0) {
		color = mix(color, vec3(0.03, 0.028, 0.028) * (0.75 + 0.5 * fine), black);
		roughness = mix(roughness, 0.92, black);
		if (away < 3000.0) {
			float split = volcano_cracks(flat_at, along_x, along_y, nearest_volcano(flat_at)) * black * (1.0 - smoothstep(1500.0, 3000.0, away));
			color = mix(color, vec3(0.01), split * 0.9);
			// Only some of the cracks, in patches of the floor.
			float hot = smoothstep(0.62, 0.7, noise_at(flat_at.yx - 17.0, along_x.yx, along_y.yx, 1.0 / 151.0)) * volcano.y;
			float flicker = 0.75 + 0.25 * sin(TIME * 1.1 + flat_at.x * 0.043 + flat_at.y * 0.061);
			magma = vec3(1.0, 0.25, 0.03) * 3.0 * split * hot * flicker;
		}
	}
	ALBEDO = color * mix(1.0, 0.6, wet);
	SPECULAR = mix(0.5, 0.2, black);
	// Under rainforest hardly anything but the green gloom reaches the ground: enough to see it is earth.
	EMISSION = magma + color * dot(world_zenith_color + world_horizon_color, vec3(0.05, 0.08, 0.03)) * lush * woods * 2.0;
	ROUGHNESS = mix(roughness, 0.5, wet * 0.8);
	SPECULAR = mix(max(0.12, 0.5 * lake_ice), 0.3, wet);
	FOG = world_haze_at(world_pos);
}
