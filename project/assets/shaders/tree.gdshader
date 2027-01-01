shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// A tree or bush close up (TreeMeshes): one surface is wood, the other leaves. Further away
// tree_far.gdshader takes over. All trees share one wind: where the gusts are is the same for
// grass, bushes and trees, so a whole wood sways in waves.
// UV: around the branch; leaves: the place on their face, in tree heights. UV2: how far out on its branch 0..1, height 0..1.
// COLOR: light that reaches there inside the crown, a number for each lump of leaves, one for each face.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/plant.gdshaderinc"
#include "res://assets/shaders/tree_common.gdshaderinc"

uniform bool leafy = false;
// Single leaves, to repeat every LEAF_TILE metres (MaterialLibrary.leaf_texture): red = how light
// one is, green = whether there is one; blue and alpha the same for needles.
uniform sampler2D leaves : filter_linear_mipmap_anisotropic, repeat_enable;
const float LEAF_TILE = 1.9;
const float LEAVES_FROM = 22.0;   // metres: single leaves merge into plain faces from here ...
const float LEAVES_TO = 46.0;     // ... to here

varying vec3 world_pos;
varying flat vec4 traits;
varying flat int kind;
varying vec3 facing;
varying float shown;
varying flat float tallness;
varying flat float blowing;
varying vec3 grown;               // metres in the tree's own frame

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y - 0.12);   // its foot a little in the ground
	traits = vec4(INSTANCE_CUSTOM.xyz, item_damp(INSTANCE_CUSTOM.w));
	kind = tree_kind(traits.y);
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 0.0)).xyz;
	float tall = length(MODEL_MATRIX[1].xyz);
	if (kind != DEAD) {   // which is stiff
		point = plant_bend(point, flat_at, base, UV2.y, tall, traits.z);
	}
	grown = VERTEX * tall;
	// Branches swing on their own, more the further out. Neighbouring places swing nearly alike, so
	// a lump of leaves goes with its branch as a whole instead of crumpling.
	float time = world_state.x;
	float strength = kind == DEAD ? 0.0 : 1.0 - exp(-length(wind) * 0.08);
	float own = traits.z * 40.0 + dot(VERTEX, vec3(2.3, 1.1, 1.7));
	point += vec3(sin(time * 1.3 + own), 0.5 * sin(time * 1.7 + own * 1.3), cos(time * 1.1 + own)) * (UV2.x * 0.009 * tall * strength);
	if (leafy && !IN_SHADOW_PASS) {   // and the leaves quiver (not their shadows: too fine to show but as flicker)
		float quiver = dot(VERTEX, vec3(91.0, 57.0, 73.0));
		point += vec3(sin(time * 7.0 + quiver), sin(time * 8.3 + quiver * 1.7), sin(time * 6.1 + quiver * 2.3)) * (UV2.x * 0.0016 * tall * strength);
	}
	tallness = tall;
	blowing = strength;
	facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	// For its shadow a crown is a little smaller, so its leaves never shade themselves: that would
	// show as stripes crawling over them (worst on bushes, which are small and sway the most).
	if (leafy && IN_SHADOW_PASS) {
		point -= facing * min(0.035 * tall, 0.3);
	}
	world_pos = base + point;
	float away = length(vec2(distance(flat_at, world_place.xz), world_place.y));
	shown = world_place.w > 0.5 ? 0.0 : (1.0 - smoothstep(reach.x, reach.y, away)) * item_shown(INSTANCE_CUSTOM.w);
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
}

void fragment() {
	// The picture appears as this disappears, pixel by pixel. Not so its shadow: the pixels of the
	// shadow's own picture move as the camera does, and the shadow would crawl. It goes all at once,
	// half way.
	if (IN_SHADOW_PASS ? shown < 0.5 : screen_pattern(FRAGCOORD.xy) >= shown) {
		discard;
	}
	float snow = smoothstep(0.35, 0.75, traits.x);
	if (leafy) {
		// Falling leaves: up close one by one, further off whole clusters, one after the other.
		float left = leaves_left(kind, traits.z);
		// (Broad leaves are the faces of the model themselves.)
		float close_by = world_quality > 0.5 && kind != BROAD_LEAVED ? 1.0 - smoothstep(LEAVES_FROM, LEAVES_TO, length(VERTEX)) : 0.0;
		float cluster = fract(COLOR.g * 13.7 + traits.z);
		// Pixel by pixel from one to the other, so nothing jumps as one comes closer.
		bool by_leaf = close_by > 0.0 && !IN_SHADOW_PASS && screen_pattern(FRAGCOORD.yx + 3.0) < close_by;
		if (!by_leaf && left < 0.999 && cluster > left) {
			discard;
		}
		// Single leaves up close, with gaps between them, each stirring a little in the wind.
		float tone = 1.0;
		if (close_by > 0.0) {
			vec2 at = UV * tallness / LEAF_TILE + COLOR.b * 7.0;
			float stir = world_state.x * 5.0 + dot(at, vec2(19.0, 23.0)) + COLOR.g * 40.0;
			at += vec2(sin(stir), cos(stir * 1.3)) * 0.009 * blowing;
			vec4 found = texture(leaves, at);
			vec2 leaf = kind <= 1 ? found.ba : found.rg;
			if (leaf.y < 0.42 * close_by) {
				discard;
			}
			// Which leaf this is (each has its own shade), and so when it falls.
			if (by_leaf && left < 0.999 && fract(leaf.x * 31.0 + cluster * 3.0) > left) {
				discard;
			}
			tone = mix(1.0, (0.45 + 1.1 * leaf.x) * (1.0 + 0.12 * blowing * sin(stir * 1.1 + leaf.x * 30.0)), close_by);
		}
		vec3 color = leaf_color(kind, traits.z) * tone * (0.72 + 0.4 * COLOR.b) * (0.35 + 0.65 * COLOR.r);
		color *= mix(vec3(1.0), vec3(1.35, 1.0, 0.55), traits.w);   // in the deep shade of rainforest the sky's blue would turn them teal
		color = mix(color, vec3(0.72, 0.77, 0.83), snow * smoothstep(0.0, 0.5, facing.y + 0.25 * COLOR.b));
		ALBEDO = color;
		BACKLIGHT = color * 0.6;
		EMISSION = color * sky_through_leaves();
		ROUGHNESS = 0.8;
		SPECULAR = 0.15;
		NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);   // both sides are lit alike
	} else {
		vec3 color = bark_color(kind, traits.w);
		float around = UV.x * 6.0;
		if (kind == 6) {   // a cactus: its ribs are part of the model
			color *= mix(0.8, 1.3, COLOR.b) * (0.85 + 0.3 * fract(traits.z * 9.1));
		} else {
			float grain = texture(noise, vec2(around * 0.12, UV2.y * 0.5 + traits.z)).r;
			color *= (0.7 + 0.5 * COLOR.b) * (0.75 + 0.5 * grain);
			if (kind != 3) {   // ridges of bark running up the trunk, dark furrows between them
				float wander = texture(noise, vec2(around * 0.05, UV2.y * 0.9 + traits.z * 3.0)).r;
				float ridge = abs(sin(UV.x * 6.2831853 * 9.0 + wander * 7.0));
				color *= mix(0.45, 1.12, smoothstep(0.12, 0.55, ridge));
			}
			if (kind == 3) {   // birch: dark scars across white bark, dark at the foot
				float scars = texture(noise, vec2(around * 0.03 + traits.z, UV2.y * 2.2)).r;
				color *= mix(1.0, 0.2, smoothstep(0.58, 0.66, scars)) * mix(0.35, 1.0, smoothstep(0.0, 0.12, UV2.y));
			}
		}
		color *= 0.5 + 0.5 * COLOR.r;
		// Moss: patches of all sizes, most at the foot and on the side away from the sun, fewer and
		// smaller the higher up; on what lies on the ground, mostly on top.
		float mossy = mossiness(kind, traits);
		if (mossy > 0.0) {
			vec2 on = vec2(grown.x - grown.z, grown.y + 0.4 * grown.x) + traits.z * 37.0;
			float patches = 0.55 * texture(noise, on * 0.13).r + 0.3 * texture(noise, on.yx * 0.45).r + 0.15 * texture(noise, on * 1.9).r;
			float fine = texture(noise, on * 3.1).r;
			mossy *= kind == DEAD ? 1.0 : 1.0 - smoothstep(0.0, mix(5.0, 17.0, traits.w), grown.y);
			float favoured = 0.05 * facing.z * (world_sun.z > 0.0 ? -1.0 : 1.0) + 0.09 * facing.y;
			float moss = smoothstep(0.0, 0.05, patches + favoured + 0.04 * (fine - 0.5) - mix(0.72, 0.4, mossy));
			color = mix(color, moss_color(traits.w, fine) * (0.75 + 0.4 * COLOR.b), moss);
		}
		color = mix(color, vec3(0.72, 0.77, 0.83), snow * smoothstep(0.45, 0.75, facing.y));
		ALBEDO = color;
		// Under its crown and among others a trunk gets little of the sky's light, least low down:
		// without this the blue of the sky washes bark out to a pale grey. Most of what does get there
		// comes off leaves and ground, so it has no colour of its own.
		float open = mix(0.55, 0.9, smoothstep(0.0, 0.6, UV2.y)) * (kind == 6 ? 1.0 : 0.85);   // a cactus stands in the open
		AO = open * 0.35;
		EMISSION = color * vec3(1.06, 1.0, 0.9) * dot(sky_through_leaves(), vec3(0.3, 0.5, 0.2)) * open * 1.6;
		AO_LIGHT_AFFECT = 0.0;
		ROUGHNESS = mix(0.95, 0.75, traits.w);   // wet
		SPECULAR = 0.15;
		NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	}
	FOG = world_haze_at(world_pos);
}
