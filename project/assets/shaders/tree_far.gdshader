shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Trees too far away for their models: one flat picture each, of the same model (tree_bake.gdshader,
// Forests), turned to the camera. Seen from high above it lies flat and shows the crown from above.
// They also throw the shadows, for the models close up too: turned to the sun.
// Pictures: one for each model, in rows of twelve; first all from the side, then without leaves, then
// from above. Red = light, green = leaves (else wood), blue = how much it faces up.
// `directions` holds which way each place looks, so sun, shade, dusk and moonlight fall on them as on
// the models.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/tree_common.gdshaderinc"

uniform sampler2D pictures : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D directions : filter_linear_mipmap, repeat_disable;
// The wave of wind rolling over everything (WeatherEffects): its direction, how far it has
// rolled (radians), how strongly it blows 0..1.
uniform vec4 wave = vec4(1.0, 0.0, 0.0, 0.2);
// Metres up to which trees throw shadows (Forests.SHADOWS). Their shadows are turned on for whole
// cells of the forest, so each tree beyond this shrinks to nothing in the shadow pass; the ground
// under the woods stands in for it (terrain.gdshader, tree_shadow_reach).
uniform float shadow_reach = 160.0;

const vec2 TILES = vec2(12.0, 12.0);
const float ROWS_EACH = 4.0;     // rows of one look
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

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y - 0.12);
	traits = INSTANCE_CUSTOM;
	kind = tree_kind(traits.y);
	float model = floor(traits.y + 0.5);
	float tall = length(MODEL_MATRIX[1].xyz);
	float wide = length(vec2(MODEL_MATRIX[0].x, MODEL_MATRIX[0].z));
	float away = length(vec2(distance(flat_at, world_place.xz), world_place.y));
	shown = smoothstep(reach.x, reach.y, away);
	float size = (1.0 - smoothstep(reach.z, reach.w, away)) * step(0.001, shown) * (world_place.w > 0.5 ? 0.0 : 1.0);
	vec3 up = up_at(base);
	vec3 to_eye = normalize(world_view.xyz - (base + up * tall * 0.5));
	float above = dot(to_eye, up);
	if (IN_SHADOW_PASS) {
		shown = 1.0;
		size = 1.0 - smoothstep(shadow_reach * 0.8, shadow_reach, away);
		to_eye = world_sun_direction;
		above = min(dot(to_eye, up), 0.7);
	}
	vec3 level = normalize(to_eye - up * dot(to_eye, up) + vec3(1e-5, 0.0, 0.0));
	sideways = normalize(cross(up, level));
	upward = up;
	from_above = step(0.72 + 0.12 * traits.z, above);
	vec3 point;
	if (from_above > 0.5) {
		point = (sideways * VERTEX.x * wide - level * VERTEX.y * wide) * TILE_SIZE + up * tall * 0.6;
	} else {
		// Leans back with the view, so it never looks thin.
		float lean = asin(clamp(above, -1.0, 1.0)) * 0.65;
		vec3 rise = up * cos(lean) - level * sin(lean);
		point = sideways * VERTEX.x * TILE_SIZE * wide + rise * ((VERTEX.y + 0.5) * TILE_SIZE - 0.05) * tall;
		// The same wave as everything else, but every part of it just shifts with the height.
		float gust = 0.5 + 0.5 * sin(dot(flat_at - world_place.xz, wave.xy) * 6.2831853 / WAVE_LENGTH - wave.z);
		point += vec3(wave.x, 0.0, wave.y) * (0.35 + gust) * wave.w * 0.075 * tall   // about as far as the models lean (plant_bend, sway 0.08)
				 * (VERTEX.y + 0.5) * (VERTEX.y + 0.5)
				* (1.0 - smoothstep(150.0, 400.0, away));   // far away woods stand still
	}
	tile = vec2(mod(model, TILES.x), floor(model / TILES.x) + (from_above > 0.5 ? ROWS_EACH * 2.0 : 0.0));
	facing = normalize(mix(level, up, 0.45));
	world_pos = base + point * size;
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
}

vec4 picture(vec2 uv, float row, vec2 along_x, vec2 along_y) {
	// A little inside its tile, so the neighbours never bleed in.
	vec2 at = (vec2(tile.x, tile.y + row) + clamp(uv, 0.02, 0.98)) / TILES;
	return textureGrad(pictures, at, along_x / TILES, along_y / TILES);
}

void fragment() {
	if (screen_pattern(FRAGCOORD.xy) < 1.0 - shown) {
		discard;
	}
	vec2 uv = UV;
	vec2 along_x = dFdx(uv);
	vec2 along_y = dFdy(uv);
	vec4 found = picture(uv, 0.0, along_x, along_y);
	float left = leaves_left(kind, traits.z);
	float row = 0.0;
	if (left < 0.999) {
		// Clumps of the crown go bare one after the other; behind them are the branches.
		vec2 clump = floor(uv * 22.0);
		float gone = fract(sin(dot(clump, vec2(12.9898, 78.233)) + traits.z * 40.0) * 43758.5453);
		if (gone > left) {
			found = from_above > 0.5 ? vec4(0.5, 0.0, 0.5, found.a * 0.45) : picture(uv, ROWS_EACH, along_x, along_y);
			row = from_above > 0.5 ? 0.0 : ROWS_EACH;
		}
	}
	// Small pictures lose their edges: make up for it, or woods would thin out with distance.
	float pixels = max(length(along_x), length(along_y)) * 256.0;
	if (found.a * (1.0 + 0.35 * log2(max(pixels, 1.0))) < 0.45) {
		discard;
	}
	vec3 light = found.rgb / max(found.a, 0.2);   // drawn over black
	light = min(light, vec3(1.0));
	float leaf = smoothstep(0.06, 0.3, light.g);
	// The shadow of a crown has gaps: patches of sunlight on the ground below. They are a few shadow
	// texels across and stand still: finer or moving gaps fall between the shadow map's texels and
	// its soft-shadow samples, and show as grain that crawls. Not on the lowest quality.
	if (IN_SHADOW_PASS && leaf > 0.5 && world_quality > 0.5) {
		vec2 at = uv * 34.0 + traits.z * 977.0;
		float gaps = 0.7 * wrapped_noise(at, 4096.0) + 0.3 * wrapped_noise(at * 1.9, 4096.0);
		if (gaps > 0.68) {
			discard;
		}
	}
	vec3 color = mix(BARK[kind] * (0.5 + 0.7 * light.r), leaf_color(kind, traits.z) * light.r * 1.1, leaf);
	color = mix(color, vec3(0.72, 0.77, 0.83), smoothstep(0.35, 0.75, traits.x) * smoothstep(0.1, 0.85, light.b) * 0.7);
	ALBEDO = color;
	BACKLIGHT = color * 0.45 * leaf;
	EMISSION = color * sky_through_leaves();
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
	// The faces of the model, less and less of them further away, where the crown is just round.
	vec2 at = (vec2(tile.x, tile.y + row) + clamp(uv, 0.02, 0.98)) / TILES;
	vec4 way = textureGrad(directions, at, along_x / TILES, along_y / TILES);
	vec3 look = (way.rgb / max(way.a, 0.2)) * 2.0 - 1.0;
	vec3 toward = from_above > 0.5 ? upward : normalize(cross(sideways, upward));
	vec3 rise = from_above > 0.5 ? -normalize(cross(sideways, upward)) : upward;
	vec3 face = sideways * look.x + rise * look.y + toward * look.z;
	vec3 round = facing + sideways * (uv.x - 0.5) * 1.6;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(round * 0.35 + face), 0.0)).xyz);
	FOG = world_haze_at(world_pos);
}
