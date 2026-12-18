shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// A tree or bush close up (TreeMeshes): one surface is wood, the other leaves. Further away
// tree_far.gdshader takes over. All trees share one wind: where the gusts are is the same for
// grass, bushes and trees, so a whole wood sways in waves.
// UV: place on the leaf picture. UV2: how far out on its branch 0..1, height 0..1.
// COLOR.r: light that reaches there inside the crown.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/plant.gdshaderinc"
#include "res://assets/shaders/tree_common.gdshaderinc"

uniform bool leafy = false;
uniform sampler2D leaf_pictures : filter_linear_mipmap_anisotropic, repeat_disable;

varying vec3 world_pos;
varying flat vec4 traits;
varying flat int kind;
varying vec3 facing;
varying float shown;

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y - 0.12);   // its foot a little in the ground
	traits = INSTANCE_CUSTOM;
	kind = tree_kind(traits.y);
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 0.0)).xyz;
	float tall = length(MODEL_MATRIX[1].xyz);
	point = plant_bend(point, flat_at, base, UV2.y, tall, traits.z);
	// Branches swing and leaves flutter on their own, more the further out.
	float time = world_state.x;
	float strength = 1.0 - exp(-length(wind) * 0.08);
	float own = traits.z * 40.0 + dot(VERTEX, vec3(17.0, 9.0, 13.0));
	point += vec3(sin(time * 1.9 + own), 0.6 * sin(time * 2.3 + own * 1.3), cos(time * 1.6 + own)) * (UV2.x * 0.012 * tall * strength);
	if (leafy) {
		point += NORMAL * sin(time * 7.0 + own * 5.0) * 0.02 * strength;
	}
	world_pos = base + point;
	facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	float away = length(vec2(distance(flat_at, world_place.xz), world_place.y));
	shown = world_place.w > 0.5 ? 0.0 : 1.0 - smoothstep(reach.x, reach.y, away);
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
}

void fragment() {
	// The picture appears as this disappears, pixel by pixel.
	if (screen_pattern(FRAGCOORD.xy) >= shown) {
		discard;
	}
	float snow = smoothstep(0.35, 0.75, traits.x);
	if (leafy) {
		// Four pictures side by side; TreeMeshes puts UV on the right one.
		vec4 leaf = texture(leaf_pictures, UV);
		float lod = textureQueryLod(leaf_pictures, UV).x;
		if (leaf.a * (1.0 + max(lod, 0.0) * 0.3) < 0.5) {
			discard;
		}
		// Falling leaves leave whole clusters bare, one after the other.
		if (fract(COLOR.g * 13.7 + traits.z) > leaves_left(kind, traits.z)) {
			discard;
		}
		vec3 color = leaf_color(kind, traits.z) * (0.45 + 0.75 * leaf.r) * (0.35 + 0.65 * COLOR.r);
		color = mix(color, vec3(0.72, 0.77, 0.83), snow * smoothstep(-0.7, 0.7, facing.y) * smoothstep(0.4, 0.85, leaf.r));
		ALBEDO = color;
		BACKLIGHT = color * 0.9;
		EMISSION = color * sky_through_leaves();
		ROUGHNESS = 0.8;
		SPECULAR = 0.15;
		NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);   // both sides are lit like the crown they are part of
	} else {
		vec3 color = BARK[kind];
		float around = UV.x * 6.0;
		if (kind == 6) {   // a cactus: ribs, lighter on their edges
			color *= 0.75 + 0.55 * pow(abs(sin(UV.x * 6.2831853 * 5.0)), 3.0);
		} else {
			float grain = texture(noise, vec2(around * 0.12, UV2.y * 0.5 + traits.z)).r;
			color *= 0.55 + 0.9 * grain;
			if (kind == 3) {   // birch: dark scars across white bark, dark at the foot
				float scars = texture(noise, vec2(around * 0.03 + traits.z, UV2.y * 2.2)).r;
				color *= mix(1.0, 0.2, smoothstep(0.58, 0.66, scars)) * mix(0.35, 1.0, smoothstep(0.0, 0.12, UV2.y));
			}
		}
		color *= 0.5 + 0.5 * COLOR.r;
		color = mix(color, vec3(0.72, 0.77, 0.83), snow * smoothstep(0.45, 0.75, facing.y));
		ALBEDO = color;
		ROUGHNESS = 0.95;
		SPECULAR = 0.15;
		NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	}
	FOG = world_haze_at(world_pos);
}
