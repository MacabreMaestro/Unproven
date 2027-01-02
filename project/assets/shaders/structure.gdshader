shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;   // walls are seen from inside while they are put together
// Structures close up: every part of the model. CUSTOM0 = the middle of a part and its turn (assembly.gdshaderinc).
// UV: on a sign the place on it, 0..1 across and up, UV2 its width and height; else 0.

#include "res://assets/shaders/structure.gdshaderinc"
#include "res://assets/shaders/assembly.gdshaderinc"

uniform vec4 times = vec4(3.0, 0.35, 1.1, 0.06);   // structure_state.h: rise_time, fall_time
uniform sampler2D words : filter_linear_mipmap_anisotropic;   // lettering, white on black, WORDS rows of two (Structures)
uniform vec2 words_of[64];    // for each kind: the first it may bear and how many
const float WORDS = 16.0;
const float WORD_ASPECT = 8.0;

varying vec3 world_pos;
varying vec3 facing;
varying vec3 model_pos;
varying vec3 model_normal;
varying flat vec4 traits;      // row, chance, number of the part 0..1, kind
varying flat int slot;
varying float shown;

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y);
	int kind = int(INSTANCE_CUSTOM.z);
	float chance = fract(INSTANCE_CUSTOM.z);
	slot = int(COLOR.r * 255.0 + 0.5);
	vec4 far = reaches[kind];
	float away = structure_distance(flat_at);
	shown = (1.0 - smoothstep(far.x * 0.82, far.x, away)) * put_there(INSTANCE_CUSTOM.w);
	vec3 point = VERTEX;
	vec3 normal = NORMAL;
	float size = min(far.w, 40.0);
	if (INSTANCE_CUSTOM.y > 0.0) {
		shown = assembly_rise(point, normal, CUSTOM0, (world_ticks - INSTANCE_CUSTOM.y) / (times.x + times.y * size)) * (1.0 - smoothstep(200.0, 250.0, away));
	} else if (INSTANCE_CUSTOM.y < 0.0) {
		shown = assembly_fall(point, normal, CUSTOM0, world_ticks + INSTANCE_CUSTOM.y, times.z + times.w * size, chance) * (1.0 - smoothstep(200.0, 250.0, away));
	}
	model_pos = VERTEX;
	model_normal = NORMAL;
	traits = vec4(INSTANCE_CUSTOM.x, chance, fract(sin(dot(CUSTOM0.xyz, vec3(3.17, 7.31, 5.77))) * 43.7), float(kind));
	facing = normalize(mat3(MODEL_MATRIX) * normal);
	world_pos = base + mat3(MODEL_MATRIX) * point;
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	VERTEX = shown <= 0.0 ? vec3(0.0, 0.0, 1e9) : (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
}

void fragment() {
	if (screen_pattern(FRAGCOORD.xy) >= shown) {
		discard;
	}
	vec3 out_way = normalize(FRONT_FACING ? facing : -facing);
	float away = length(VERTEX);
	// Metres along and up whatever way the face looks.
	vec3 side = abs(model_normal);
	vec2 at = side.y > 0.6 ? model_pos.xz : vec2(side.x > side.z ? model_pos.z : model_pos.x, model_pos.y);
	vec3 color = palette_color(traits.x, slot);
	float roughness = 0.88;
	float pixel = max(fwidth(at.x), fwidth(at.y));
	float tone = traits.z - 0.5;
	if (slot == PRIMARY || slot == SECONDARY || slot == CONCRETE) {
		// Plaster: blotches, and dirt that has crept up from the ground and down from the sills.
		float blotch = grain_at(at * 0.11 + traits.y * 3.0, away, 90.0);
		float fine = grain_at(at * 0.9, away, 25.0);
		color *= 1.0 + 0.16 * blotch + 0.1 * fine;
		if (side.y < 0.6) {
			color *= 1.0 - 0.2 * (1.0 - smoothstep(0.0, 1.1 + blotch, model_pos.y));
		}
		if (slot == SECONDARY && side.y < 0.6 && away < 45.0) {   // brick
			float course = floor(at.y / 0.085 - 0.5);
			float joint = max(line_at((fract(at.y / 0.085) - 0.5) * 0.085, 0.006, pixel), line_at((fract(at.x / 0.24 + 0.5 * mod(floor(at.y / 0.085 - 0.5), 2.0)) - 0.5) * 0.24, 0.006, pixel));
			float fade = 1.0 - smoothstep(12.0, 45.0, away);
			float own = fract(sin(dot(vec2(floor(at.x / 0.24 + 0.5 * mod(course, 2.0)), course), vec2(12.9898, 78.233))) * 43758.5);
			color *= 1.0 + fade * 0.22 * (own - 0.5);
			color = mix(color, color * 1.35 + 0.03, joint * fade * 0.6);
		}
	} else if (slot == ROOF) {
		// Rows of tiles, each a little different.
		float fade = 1.0 - smoothstep(20.0, 70.0, away);
		float row = floor(at.y / 0.34);
		float along = at.x / 0.3 + 0.5 * mod(row, 2.0);
		vec2 tile = side.y > 0.6 ? floor(model_pos.xz / 0.34) : vec2(floor(along), row);
		float own = fract(sin(dot(tile, vec2(12.9898, 78.233))) * 43758.5);
		float edge = side.y > 0.97 ? 0.0 : line_at((fract(at.y / 0.34) - 0.03) * 0.34, 0.016, pixel);
		color *= 1.0 + fade * 0.2 * (own - 0.5) + 0.14 * grain_at(at * 0.07, away, 200.0);
		color *= 1.0 - 0.4 * edge * fade;
	} else if (slot == WOOD || slot == CANVAS) {
		float planks = slot == WOOD ? texture(noise, vec2(at.x * 0.7 + at.y * 0.05, at.y * 0.09)).r - 0.5 : grain_at(at * 0.6, away, 40.0);
		color *= 1.0 + 0.22 * tone + 0.35 * planks * (1.0 - smoothstep(25.0, 80.0, away));
	} else if (slot == EARTH) {
		color *= 0.9 + 0.5 * grain_at(at * 0.13, away, 300.0) + 0.4 * grain_at(at * 1.1, away, 40.0) + 0.1;
		roughness = 0.97;
	} else if (slot == METAL || slot == ACCENT || slot == TRIM) {
		color *= 1.0 + 0.12 * tone + 0.12 * grain_at(at * 0.4, away, 40.0);
		roughness = 0.62;
	} else if (slot == GLASS) {
		roughness = 0.12;
		// Every third or so is lit at night; by day dark rooms behind the sky's mirror.
		float lit = step(0.62, fract(traits.z * 17.0 + traits.y * 5.0)) * night_at(world_pos);
		color *= 0.55 + 0.25 * smoothstep(0.0, 1.0, fract(at.y * 0.7));
		EMISSION = LIT_COLOR * lit * 0.75;
	} else if (slot == LAMP) {
		EMISSION = vec3(1.0, 0.72, 0.38) * 5.0 * night_at(world_pos);
	} else if (slot == SIGN && UV2.x > 0.0) {
		vec2 pick = words_of[int(traits.w)];
		if (pick.y > 0.0) {
			float word = pick.x + floor(traits.y * pick.y * 0.999);
			// As large as fits, in the middle.
			float fit = min(UV2.x / WORD_ASPECT, UV2.y) * 0.86;
			vec2 in_it = vec2((UV.x - 0.5) * UV2.x / (fit * WORD_ASPECT) + 0.5, 0.5 - (UV.y - 0.5) * UV2.y / fit);
			if (in_it.x > 0.0 && in_it.x < 1.0 && in_it.y > 0.0 && in_it.y < 1.0) {
				float ink = texture(words, (vec2(mod(word, 2.0), floor(word / 2.0)) + in_it) / vec2(2.0, WORDS)).r;
				color = mix(color, palette_color(traits.x, TRIM) * 0.6, ink);
			}
		}
	}
	if (!FRONT_FACING && slot != SIGN && slot != CANVAS && slot != WOOD) {   // bare boards inside
		color = mix(color, palette_color(traits.x, WOOD), 0.6) * 0.7;
	}
	ALBEDO = color;
	float rain = wetness * smoothstep(-0.2, 0.3, out_way.y);
	ALBEDO *= 1.0 - 0.25 * rain;
	ROUGHNESS = mix(roughness, 0.35, rain);
	SPECULAR = slot == GLASS ? 0.6 : 0.2;
	NORMAL = normalize((VIEW_MATRIX * vec4(out_way, 0.0)).xyz);
	AO = sky_share(out_way, up_at(world_pos));
	FOG = world_haze_at(world_pos);
}
