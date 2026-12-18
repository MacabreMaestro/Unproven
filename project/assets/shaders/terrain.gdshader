shader_type spatial;
render_mode cull_back;
// The ground. Tiles of several detail levels (src/core/worldgen/terrain_chunk.h) slide into each
// other with distance; every triangle is shaded flat. What the ground is made of comes per vertex:
// CUSTOM1 = rock, desert, arctic, cliff. Beaches and snow caps follow from the height.
// Texture scales are multiples of 1/4096, so moving the scene's origin in 4096 m steps
// (WorldView) never shows.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform float lod_range = 268.8;   // UnpTerrainView.get_base_range()
uniform vec3 grass_color : source_color = vec3(0.2, 0.31, 0.12);
uniform vec3 grass_dry_color : source_color = vec3(0.39, 0.39, 0.18);
uniform vec3 sand_color : source_color = vec3(0.7, 0.62, 0.45);
uniform vec3 seabed_color : source_color = vec3(0.36, 0.38, 0.32);
uniform vec3 desert_color : source_color = vec3(0.76, 0.56, 0.34);
uniform vec3 snow_color : source_color = vec3(0.79, 0.83, 0.88);
uniform vec3 ice_color : source_color = vec3(0.62, 0.71, 0.79);
uniform vec3 rock_color : source_color = vec3(0.4, 0.38, 0.36);
uniform vec3 rock_dark_color : source_color = vec3(0.23, 0.23, 0.24);
uniform vec3 desert_rock_color : source_color = vec3(0.55, 0.36, 0.24);
// Footprints and scrapes near the player (Tracks): depth 0..1 in a picture that wraps around
// every `track_size` metres, kept around `track_centre` (flat place, wrapped every 4096 m).
uniform sampler2D track_map : filter_linear, repeat_enable;
uniform float track_size = 32.0;
uniform vec2 track_centre = vec2(1e9);
const float TRACK_DEPTH = 0.05;       // metres a full print goes down
uniform sampler2D detail_noise : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;   // darker and glossier while it rains

varying vec3 world_pos;     // bent around the planet
varying vec2 flat_at;       // the same place on the flat plane
varying float real_height;  // above the sea
varying vec4 materials;

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;   // tiles are only moved, never turned
	flat_at = corner.xz + VERTEX.xz;
	float range = lod_range * CUSTOM0.y;
	float blend = clamp((detail_distance(flat_at) / range - 0.85) / 0.15, 0.0, 1.0);
	real_height = mix(VERTEX.y, CUSTOM0.x, blend);
	world_pos = bend(flat_at, real_height);
	VERTEX = world_pos - corner;
	NORMAL = vec3(0.0, 1.0, 0.0);
	materials = CUSTOM1;
}

float noise_at(vec2 at, vec2 along_x, vec2 along_y, float scale) {
	return textureGrad(detail_noise, at * scale, along_x * scale, along_y * scale).r;
}

// Metres the layers of the rock are lifted here.
float rock_bending() {
	return 130.0 * (textureLod(detail_noise, flat_at / 4096.0, 5.0).r - 0.5);
}

// Rock laid down in layers: thick beds of one colour, finer ones within them, thin dark seams, and
// stains where water runs down. The beds tilt and bend gently over a long way.
// `side` = metres along the face, `side_x` and `side_y` how much that changes per pixel.
vec3 strata(float region, float fine, float desert, float side, float side_x, float side_y) {
	float level = real_height + rock_bending();
	vec2 by_x = vec2(0.0, dFdx(level));
	vec2 by_y = vec2(0.0, dFdy(level));
	float beds = noise_at(vec2(70.0, level), by_x, by_y, 1.0 / 190.0);
	float layers = noise_at(vec2(5.0, level), by_x, by_y, 1.0 / 47.0);
	float seams = noise_at(vec2(8.0, level), by_x, by_y, 1.0 / 11.0);
	float tone = smoothstep(0.25, 0.75, beds * 0.75 + layers * 0.5 - 0.12);
	// Grey stone and red-brown sandstone, darker than chalk; which one a bed is goes by the bed.
	vec3 greystone = mix(vec3(0.13, 0.125, 0.12), vec3(0.3, 0.285, 0.265), tone);
	vec3 sandstone = mix(vec3(0.14, 0.075, 0.05), vec3(0.33, 0.19, 0.125), tone);
	vec3 color = mix(greystone, sandstone, clamp(smoothstep(0.46, 0.64, beds) * 0.7 + desert + 0.5 * smoothstep(0.5, 0.7, region), 0.0, 1.0));
	color = mix(color, vec3(0.085, 0.08, 0.08), smoothstep(0.42, 0.34, beds) * 0.35);   // shale
	color *= 1.0 - 0.3 * smoothstep(0.43, 0.3, layers) - 0.16 * smoothstep(0.42, 0.32, seams);
	float stain = noise_at(vec2(side * 2.5, real_height * 0.35), vec2(side_x * 2.5, 0.0), vec2(side_y * 2.5, 0.0), 1.0 / 160.0);
	color *= 1.0 - 0.26 * smoothstep(0.52, 0.72, stain) + 0.12 * smoothstep(0.45, 0.25, stain);
	return color * (0.78 + 0.3 * fine);
}

// How far the rock of a face stands out, in metres: water has cut grooves down it, hard beds stay
// behind as ribs, and all of it is rough. `at` = metres along the face and the level in the rock.
float face_relief(vec2 at, float pixel) {
	float grooves = textureLod(detail_noise, vec2(at.x, at.y * 0.3) / 340.0, log2(max(pixel * 512.0 / 340.0, 2.0))).r;
	float ribs = textureLod(detail_noise, vec2(5.0 + at.x / 900.0, at.y / 47.0), log2(max(pixel * 512.0 / 47.0, 1.0))).r;
	float rough = textureLod(detail_noise, vec2(at.x * 0.7, at.y) / 23.0, log2(max(pixel * 512.0 / 23.0, 1.0))).r;
	return smoothstep(0.3, 0.48, grooves) * 5.0 + smoothstep(0.38, 0.56, ribs) * 1.6 + rough * 1.2;
}

float caustic_net(vec2 p, float t) {
	vec2 q = p + vec2(sin(p.y + t * 0.9), sin(p.x - t * 0.8));
	q += 0.6 * vec2(sin(q.y * 2.0 - t * 1.1), sin(q.x * 2.0 + t * 1.3));
	return pow(1.0 - abs(sin(q.x) * cos(q.y)), 6.0);
}

// Light that the waves gather on the sea floor: two nets of different size and direction where
// both are bright, in patches that drift; so it never shows the same pattern twice. Everything
// repeats after ORIGIN_STEP (4096 m), like the scene's moves.
float caustics(vec2 at) {
	float t = world_state.x;
	vec2 p = at * (6.2831853 * 420.0 / 4096.0);
	vec2 r = vec2(at.x * 0.8 - at.y * 0.6, at.x * 0.6 + at.y * 0.8) * (6.2831853 * 290.0 / 4096.0);
	float nets = sqrt(caustic_net(p, t) * caustic_net(r + 3.1, t * 1.27));
	float patches = smoothstep(0.3, 0.7, textureLod(detail_noise, at / 32.0 + vec2(t * 0.0021, t * 0.0013), 2.0).r);
	return (nets * 1.5 - 0.12) * mix(0.25, 1.0, patches);
}

void fragment() {
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = dot(facet, VIEW) < 0.0 ? -facet : facet;
	vec3 world_facet = (INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz;
	// Gentle ground gets a little more relief than it has, so its triangles read as such.
	vec3 upright = up_at(world_pos);
	float up = clamp(dot(world_facet, upright), 0.0, 1.0);
	vec3 aside = world_facet - upright * up;
	float exaggerate = mix(1.9, 1.0, smoothstep(0.02, 0.25, length(aside)));
	NORMAL = normalize((VIEW_MATRIX * vec4(upright * up + aside * exaggerate, 0.0)).xyz);

	// Each pattern fades before it is seen to repeat. Far away the ground has one plain colour per
	// place and nothing is looked up.
	float away = length(VERTEX);
	vec2 along_x = dFdx(flat_at);
	vec2 along_y = dFdy(flat_at);
	float region = 0.5;
	float large = 0.5;
	float fine = 0.5;
	if (away < 60000.0) {
		region = mix(noise_at(flat_at, along_x, along_y, 1.0 / 4096.0), 0.5, smoothstep(15000.0, 60000.0, away));
	}
	float field = region;
	if (away < 9000.0) {
		field = mix(noise_at(flat_at.yx, along_x.yx, along_y.yx, 5.0 / 4096.0), region, smoothstep(2000.0, 9000.0, away));
	}
	if (away < 900.0) {
		large = mix(noise_at(flat_at, along_x, along_y, 1.0 / 64.0), 0.5, smoothstep(150.0, 900.0, away));
		fine = mix(noise_at(flat_at, along_x, along_y, 13.0 / 64.0), noise_at(flat_at, along_x, along_y, 88.0 / 64.0), 0.45);
		fine = mix(fine, 0.5, smoothstep(400.0, 900.0, away));
	}
	float broad = mix(mix(region, field, 0.5), large, 0.3);

	float desert = materials.g;
	float arctic = materials.b;
	vec3 color = mix(grass_color, grass_dry_color, smoothstep(0.35, 0.7, broad)) * (0.8 + 0.4 * fine);
	color = mix(color, desert_color * (0.88 + 0.12 * broad + 0.12 * fine), desert);
	color = mix(color, mix(snow_color, ice_color, smoothstep(0.55, 0.8, large)) * (0.94 + 0.08 * fine), arctic);
	// Ground is matte: soil, grass and sand hardly mirror anything. Patches differ a little.
	float roughness = mix(0.97, 0.82, arctic) - 0.05 * fine;

	// Beaches, then the sea floor.
	float sand = (1.0 - smoothstep(2.2, 4.2, real_height + 2.5 * (large - 0.5))) * (1.0 - materials.a) * (1.0 - 0.8 * arctic);
	vec3 shore = mix(sand_color, seabed_color, smoothstep(-2.0, -25.0, real_height)) * (0.92 + 0.14 * fine);
	shore *= mix(0.72, 1.0, smoothstep(-0.2, 0.7, real_height));   // wet where the waves reach
	color = mix(color, shore, sand);

	float rock = max(materials.r, 1.0 - smoothstep(0.55, 0.75, up));
	rock *= 1.0 - 0.6 * smoothstep(0.86, 0.97, up) * (1.0 - materials.a);
	vec3 stone = mix(rock_dark_color, mix(rock_color, desert_rock_color, desert), fine) * (0.85 + 0.3 * broad);
	float face = max(materials.a, 0.55 * materials.r * (1.0 - smoothstep(2000.0, 8000.0, away))) * (1.0 - smoothstep(0.5, 0.8, up));
	if (face > 0.01) {
		bool by_z = abs(world_facet.x) > abs(world_facet.z);
		float side = by_z ? flat_at.y : flat_at.x;
		float side_x = by_z ? along_x.y : along_x.x;
		float side_y = by_z ? along_y.y : along_y.x;
		float pixel = max(fwidth(real_height), abs(side_x) + abs(side_y));
		vec3 rock_face = strata(region, fine, desert, side, side_x, side_y);
		if (pixel < 12.0) {
			float apart = max(pixel, 0.6);
			float level = real_height + rock_bending();
			float out_here = face_relief(vec2(side, level), pixel);
			vec2 lean = out_here - vec2(face_relief(vec2(side + apart, level), pixel), face_relief(vec2(side, level + apart), pixel));
			lean = clamp(lean / apart * 0.6, -0.6, 0.6) * (1.0 - smoothstep(4.0, 12.0, pixel)) * face;
			vec3 sideways = by_z ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
			NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(sideways * lean.x + upright * lean.y, 0.0)).xyz);
			rock_face *= mix(1.0, mix(0.62, 1.08, smoothstep(1.5, 7.0, out_here)), 1.0 - smoothstep(4.0, 12.0, pixel));
		}
		stone = mix(stone, rock_face, face);
	}
	color = mix(color, stone, rock);
	roughness = mix(roughness, 0.92, rock);

	// Snow stays on high ground that isn't too steep, and on arctic rock.
	float snow_line = 900.0 + 500.0 * (region - 0.5) + 4000.0 * desert;
	// Seen from afar it thins out gradually instead of triangle by triangle.
	float soft = 0.14 * smoothstep(300.0, 3000.0, away);
	float snow = max(smoothstep(snow_line, snow_line + 250.0, real_height), arctic * rock) * smoothstep(0.62 - soft, 0.8 + soft * 0.8, up);
	snow *= 1.0 - 0.85 * materials.a * smoothstep(0.97, 0.9, up);
	color = mix(color, snow_color, snow);

	// Light that the waves gather on the sea floor.
	if (real_height < -0.3 && away < 120.0) {
		color *= 1.0 + caustics(flat_at) * smoothstep(-0.3, -2.0, real_height) * (1.0 - smoothstep(8.0, 30.0, -real_height))
				* (1.0 - smoothstep(60.0, 120.0, away)) * world_state.w * up;
	}

	// Prints in sand and snow: lit like dents, with the shadow of their sunward edge in them.
	vec2 from_centre = mod(flat_at - track_centre + 2048.0, 4096.0) - 2048.0;
	float loose = max(max(desert, arctic), snow) * (1.0 - rock) * smoothstep(0.85, 0.95, up);
	if (loose > 0.05 && max(abs(from_centre.x), abs(from_centre.y)) < track_size * 0.45 && away < 40.0) {
		vec2 uv = flat_at / track_size;
		float texel = 1.0 / float(textureSize(track_map, 0).x);
		float edge = 1.0 - smoothstep(track_size * 0.35, track_size * 0.45, max(abs(from_centre.x), abs(from_centre.y)));
		float depth = min(textureLod(track_map, uv, 0.0).r, 1.0) * edge * loose;
		if (depth > 0.003) {
			float metres = track_size * texel;
			vec2 slope = vec2(min(textureLod(track_map, uv + vec2(texel, 0.0), 0.0).r, 1.0) - min(textureLod(track_map, uv - vec2(texel, 0.0), 0.0).r, 1.0),
					min(textureLod(track_map, uv + vec2(0.0, texel), 0.0).r, 1.0) - min(textureLod(track_map, uv - vec2(0.0, texel), 0.0).r, 1.0)) * edge * loose;
			slope *= TRACK_DEPTH / (2.0 * metres);
			vec3 east = normalize(cross(upright, vec3(0.0, 0.0, 1.0)));
			vec3 south = cross(east, upright);
			vec3 dented = normalize(upright + (east * slope.x + south * slope.y) * 2.5);   // a little more than it is, to read
			NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(dented - upright, 0.0)).xyz);
			// Toward the sun the print's edge stands higher: a little shadow in it.
			vec3 sun = world_sun_direction;
			vec2 sun_flat = vec2(dot(sun, east), dot(sun, south));
			float rise = max(dot(sun, upright), 0.05);
			vec2 toward = sun_flat / max(length(sun_flat), 0.001) * min(TRACK_DEPTH * depth / rise, 0.15);
			float there = min(textureLod(track_map, uv + toward / track_size, 0.0).r, 1.0) * edge * loose;
			float shade = smoothstep(0.03, 0.25, depth - there) * world_state.w;
			color *= (1.0 - 0.22 * depth) * (1.0 - 0.5 * shade);
			color = mix(color, color * vec3(0.86, 0.92, 1.08), snow * depth * 0.5);   // blue in the snow's dents
		}
	}

	float wet = wetness * (1.0 - max(arctic, snow));
	ALBEDO = color * mix(1.0, 0.6, wet);
	ROUGHNESS = mix(roughness, 0.5, wet * 0.8);
	SPECULAR = mix(0.12, 0.3, wet);
	FOG = world_haze_at(world_pos);
}
