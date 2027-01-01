shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Trees too far away for their models: one flat picture each, of the same model (tree_bake.gdshader,
// Forests), turned to the camera. Seen from high above it lies flat and shows the crown from above,
// turned as the tree is. They also throw the shadows, for the models close up too: turned to the sun.
// Pictures: one for each model, in rows of twelve; first all from the front (+z), then without
// leaves, then from above, then from the right (+x). From behind or from the left the same, mirrored,
// so the outline is about the model's from every side; between them one fades into the other.
// Red = light, green = leaves (else wood), blue = how much it faces up.
// `directions` holds which way each place looks, so sun, shade, dusk and moonlight fall on them as on
// the models.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/tree_common.gdshaderinc"

uniform sampler2D pictures : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D directions : source_color, filter_linear_mipmap, repeat_disable;
// The wave of wind rolling over everything (WeatherEffects): its direction, how far it has
// rolled (radians), how strongly it blows 0..1.
uniform vec4 wave = vec4(1.0, 0.0, 0.0, 0.2);
// Metres up to which trees throw shadows (Forests.SHADOWS). Their shadows are turned on for whole
// cells of the forest, so each tree beyond this shrinks to nothing in the shadow pass; the ground
// under the woods stands in for it (terrain.gdshader, tree_shadow_reach).
uniform float shadow_reach = 160.0;
// What each model fills of its picture, in tree heights (UnpForestView.get_outlines): half its width at
// the foot, at a height between, at the top; and that height, the top's, how far it reaches at all.
// The rest of the picture is empty and isn't drawn.
uniform vec3 outline_wide[TREE_MODELS];
uniform vec3 outline_high[TREE_MODELS];
uniform sampler2D chances : filter_linear, repeat_enable;   // 64 x 64 random numbers (MaterialLibrary)

const vec2 TILES = vec2(12.0, 20.0);
const float ROWS_EACH = 5.0;     // rows of one look
const float TILE_SIZE = 1.2;     // of the model's height, a picture's side (Forests)
const float WAVE_LENGTH = 38.0;  // metres, as in plant.gdshaderinc

varying vec3 world_pos;
varying flat vec4 traits;
varying flat int kind;
varying flat vec2 tile;
varying flat vec3 facing;
varying flat vec3 sideways;
varying float shown;
varying flat float from_above;
varying flat vec3 upward;        // of the picture
varying flat float side_share;   // how much of the right side's picture shows (else the front's)
varying flat vec2 mirrored;      // the front's, the right side's: 1 seen from behind, from the left

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y - 0.12);
	traits = vec4(INSTANCE_CUSTOM.xyz, item_damp(INSTANCE_CUSTOM.w));
	kind = tree_kind(traits.y);
	float model = floor(traits.y + 0.5);
	float tall = length(MODEL_MATRIX[1].xyz);
	float wide = length(vec2(MODEL_MATRIX[0].x, MODEL_MATRIX[0].z));
	float away = length(vec2(distance(flat_at, world_place.xz), world_place.y));
	shown = smoothstep(reach.x, reach.y, away) * item_shown(INSTANCE_CUSTOM.w);
	float size = (1.0 - smoothstep(reach.z, reach.w, away)) * step(0.001, shown) * (world_place.w > 0.5 ? 0.0 : 1.0);
	vec3 up = up_at(base);
	vec3 to_eye = normalize(world_view.xyz - (base + up * tall * 0.5));
	float above = dot(to_eye, up);
	if (IN_SHADOW_PASS) {
		shown = 1.0;
		size = (1.0 - smoothstep(shadow_reach * 0.8, shadow_reach, away)) * item_shown(INSTANCE_CUSTOM.w);
		// The undergrowth of rainforest stands in the shade of the trees already.
		size *= traits.w > 0.6 && (kind == 7 || kind == 8 || kind == 11 || kind == BROAD_LEAVED) ? 0.0 : 1.0;
		to_eye = world_sun_direction;
		above = min(dot(to_eye, up), 0.7);
	}
	vec3 level = normalize(to_eye - up * dot(to_eye, up) + vec3(1e-5, 0.0, 0.0));
	sideways = normalize(cross(up, level));
	upward = up;
	// Which way the tree is turned: its own front (+z) and right (+x), level.
	vec3 own_z = MODEL_MATRIX[2].xyz;
	own_z = normalize(own_z - up * dot(own_z, up) + vec3(0.0, 0.0, 1e-5));
	vec3 own_x = normalize(cross(up, own_z));
	float front = dot(level, own_z);
	float right = dot(level, own_x);
	side_share = smoothstep(-0.18, 0.18, abs(right) - abs(front));
	mirrored = vec2(step(front, 0.0), step(right, 0.0));
	// Trees with a broad crown high on a bare trunk (palms, rainforest trees) are seen from above sooner:
	// from the side their picture shows the trunk the crown would hide.
	bool high_crown = kind == 9 || kind == 10;
	from_above = step(high_crown ? 0.36 + 0.1 * traits.z : 0.72 + 0.12 * traits.z, above);
	// The square, trimmed to what the picture shows, and a bit for its blurred edge far away.
	int number = clamp(int(model), 0, TREE_MODELS - 1);
	float edge = 0.03 + (IN_SHADOW_PASS ? 0.03 : away * 0.003 / tall);
	vec3 high = outline_high[number];
	vec2 corner;
	if (from_above > 0.5) {
		corner = VERTEX.xy * min((high.z + edge) * 2.0 / TILE_SIZE, 1.0);
	} else {
		vec3 wide_at = outline_wide[number];
		bool top = VERTEX.y > 0.25;
		bool foot = VERTEX.y < -0.25;
		corner.x = VERTEX.x * min(((top ? wide_at.z : foot ? wide_at.x : wide_at.y) + edge) * 2.0 / TILE_SIZE, 1.0);
		corner.y = foot ? -0.5 : min(((top ? high.y + edge : high.x) + 0.05) / TILE_SIZE, 1.0) - 0.5;
	}
	UV = vec2(corner.x + 0.5, 0.5 - corner.y);
	vec3 point;
	if (from_above > 0.5) {
		// Lying flat at its crown, turned as the tree is: the picture's top is its back (-z).
		sideways = own_x;
		point = (own_x * corner.x * wide - own_z * corner.y * wide) * TILE_SIZE + up * tall * (high_crown ? 0.8 : 0.6);
		side_share = 0.0;
		mirrored = vec2(0.0);
	} else {
		// Leans back with the view, so it never looks thin.
		float lean = asin(clamp(above, -1.0, 1.0)) * 0.65;
		vec3 rise = up * cos(lean) - level * sin(lean);
		point = sideways * corner.x * TILE_SIZE * wide + rise * ((corner.y + 0.5) * TILE_SIZE - 0.05) * tall;
		// The same wave as everything else, but every part of it just shifts with the height.
		float gust = 0.5 + 0.5 * sin(dot(flat_at - world_place.xz, wave.xy) * 6.2831853 / WAVE_LENGTH - wave.z);
		point += vec3(wave.x, 0.0, wave.y) * (0.35 + gust) * wave.w * 0.075 * tall   // about as far as the models lean (plant_bend, sway 0.08)
				* (corner.y + 0.5) * (corner.y + 0.5)
				* (1.0 - smoothstep(150.0, 400.0, away));   // far away woods stand still
	}
	tile = vec2(mod(model, TILES.x), floor(model / TILES.x) + (from_above > 0.5 ? ROWS_EACH * 2.0 : 0.0));
	facing = normalize(mix(level, up, 0.45));
	world_pos = base + point * size;
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
}

const float SIDE_ROW = ROWS_EACH * 3.0;

// Smooth noise, one number for each whole step of `at`. This runs for every pixel of the shadow map,
// often several trees deep, so the numbers are looked up and not worked out.
float quick_noise(vec2 at) {
	vec2 i = floor(at);
	vec2 f = at - i;
	return textureLod(chances, (i + f * f * (3.0 - 2.0 * f) + 0.5) / 64.0, 0.0).r;
}

// Where in the pictures: a little inside its tile, so the neighbours never bleed in.
vec2 picture_at(vec2 uv, float row) {
	return (vec2(tile.x, tile.y + row) + clamp(uv, 0.02, 0.98)) / TILES;
}

vec4 picture(vec2 uv, float row, vec2 along_x, vec2 along_y) {
	return textureGrad(pictures, picture_at(uv, row), along_x / TILES, along_y / TILES);
}

// The front's or the right side's picture, mirrored as seen: x of uv (and of along_x) flips.
vec2 seen_uv(vec2 uv, float mirror) {
	return vec2(mix(uv.x, 1.0 - uv.x, mirror), uv.y);
}

void fragment() {
	if (screen_pattern(FRAGCOORD.xy) < 1.0 - shown) {
		discard;
	}
	vec2 uv = UV;
	vec2 along_x = dFdx(uv);
	vec2 along_y = dFdy(uv);
	// The side seen: the front's picture or the right side's, mirrored from behind or the left, and
	// between the two a mix of both.
	float side = side_share;
	vec2 front_uv = seen_uv(uv, mirrored.x);
	vec2 side_uv = seen_uv(uv, mirrored.y);
	vec4 found = side < 0.999 ? picture(front_uv, 0.0, along_x, along_y) : vec4(0.0);
	if (side > 0.001) {
		found = mix(found, picture(side_uv, SIDE_ROW, along_x, along_y), side);
	}
	float left = leaves_left(kind, traits.z);
	bool bare = false;
	if (left < 0.999) {
		// Clumps of the crown go bare one after the other; behind them are the branches.
		vec2 clump = floor(uv * 22.0);
		float gone = fract(sin(dot(clump, vec2(12.9898, 78.233)) + traits.z * 40.0) * 43758.5453);
		if (gone > left) {   // there is a bare picture only of the front
			found = from_above > 0.5 ? vec4(0.5, 0.0, 0.5, found.a * 0.45) : picture(front_uv, ROWS_EACH, along_x, along_y);
			bare = from_above < 0.5;
		}
	}
	// Small pictures lose their edges: make up for it, or woods would thin out with distance.
	float pixels = max(length(along_x), length(along_y)) * 256.0;
	if (found.a * (1.0 + 0.35 * log2(max(pixels, 1.0))) < 0.45) {
		discard;
	}
	vec3 light = found.rgb;   // full colour up to the edge (UnpForestView.finish_picture)
	float leaf = smoothstep(0.06, 0.3, light.g);
	// The shadow of a crown has gaps: patches of sunlight on the ground below. They are a few shadow
	// texels across and stand still: finer or moving gaps fall between the shadow map's texels and
	// its soft-shadow samples, and show as grain that crawls. Not on the lowest quality.
	if (IN_SHADOW_PASS && leaf > 0.5 && world_quality > 0.5) {
		vec2 at = uv * 34.0 + traits.z * 977.0;
		float gaps = 0.7 * quick_noise(at) + 0.3 * quick_noise(at * 1.9);
		if (gaps > 0.68) {
			discard;
		}
	}
	vec3 bark = bark_color(kind, traits.w) * (0.5 + 0.7 * light.r);
	bark = mix(bark, moss_color(traits.w, 0.5) * (0.5 + 0.7 * light.r), 0.55 * mossiness(kind, traits) * smoothstep(0.3, 0.9, kind == DEAD ? 1.0 : uv.y));
	vec3 color = mix(bark, leaf_color(kind, traits.z) * light.r * 1.1, leaf);
	// Snow lies on what faces up. Undersides of a crown are only seen at the edges of its boughs, where
	// they would draw a dark line round every tree: there the snow is in shade.
	float snow = smoothstep(0.35, 0.75, traits.x);
	float topside = smoothstep(0.1, 0.85, light.b);
	color = mix(color, vec3(0.72, 0.77, 0.83) * mix(0.8, 1.0, topside), snow * mix(topside * 0.7, 0.78, leaf));
	ALBEDO = color;
	BACKLIGHT = color * 0.45 * leaf;
	EMISSION = color * sky_through_leaves();
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
	// The faces of the model, less and less of them further away, where the crown is just round.
	vec2 seen = front_uv;
	float row = 0.0;
	float flip = mirrored.x;
	if (bare) {
		row = ROWS_EACH;
	} else if (side >= 0.5) {
		seen = side_uv;
		row = SIDE_ROW;
		flip = mirrored.y;
	}
	vec4 way = textureGrad(directions, picture_at(seen, row), along_x / TILES, along_y / TILES);
	vec3 look = way.rgb * 2.0 - 1.0;
	look.x *= 1.0 - 2.0 * flip;   // a mirrored picture faces the other way across
	vec3 toward = from_above > 0.5 ? upward : normalize(cross(sideways, upward));
	vec3 rise = from_above > 0.5 ? -normalize(cross(sideways, upward)) : upward;
	vec3 face = sideways * look.x + rise * look.y + toward * look.z;
	vec3 round = facing + sideways * (uv.x - 0.5) * 1.6;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(round * 0.35 + face), 0.0)).xyz);
	FOG = world_haze_at(world_pos);
}
