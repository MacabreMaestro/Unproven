shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Grass tufts, shrubs and stones (src/core/worldgen/scatter.h). Gusts roll over the plants with the
// wind, whatever moves through them pushes them aside, and everything shrinks away just before
// the object view distance so nothing pops in or out.
// INSTANCE_CUSTOM: snow, desert, chance (each 0..1).

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 color_bottom : source_color = vec3(0.14, 0.2, 0.08);
uniform vec3 color_top : source_color = vec3(0.36, 0.42, 0.19);
uniform vec3 color_dry : source_color = vec3(0.6, 0.52, 0.3);   // plants in a desert
uniform vec3 color_desert : source_color = vec3(0.55, 0.36, 0.24); // stones there
uniform vec3 color_snow : source_color = vec3(0.79, 0.83, 0.88);
uniform bool stone = false;
uniform float sway = 1.0;             // how far the top moves
uniform float fade_distance = 400.0;
uniform float roughness = 0.95;
uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
// Wind (WeatherEffects). The gusts' place moves on steadily, so a change of speed never makes
// anything jump.
uniform vec2 wind = vec2(1.0, 0.3);   // m/s
uniform vec2 gust_offset = vec2(0.0); // metres
// What is pushing plants aside: position in the scene, radius.
uniform vec4 pushers[16];
uniform int pusher_count = 0;

varying vec3 world_pos;
varying vec3 model_pos;
varying vec3 world_normal;
varying float height;
varying vec3 traits;

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y);
	float away = distance(flat_at, world_place.xz);
	float keep = 1.0 - smoothstep(0.8, 1.0, length(vec2(away, world_place.y)) / fade_distance);
	height = clamp(UV.y, 0.0, 1.0);
	traits = INSTANCE_CUSTOM.xyz;
	model_pos = VERTEX;
	vec3 position = base + (MODEL_MATRIX * vec4(VERTEX * keep, 0.0)).xyz;
	world_normal = stone ? normalize(mat3(MODEL_MATRIX) * NORMAL) : vec3(0.0, 1.0, 0.0);
	if (!stone) {
		float tall = height * height * length(MODEL_MATRIX[1].xyz) * keep;
		float speed = length(wind);
		vec2 along = wind / max(speed, 0.01);
		// Broad gusts and smaller ones within them, rolling downwind.
		float gust = textureLod(noise, (flat_at - gust_offset) * (1.0 / 128.0), 1.0).r * 0.65
				+ textureLod(noise, (flat_at - gust_offset * 1.5) * (3.0 / 128.0), 1.0).r * 0.35;
		float strength = 1.0 - exp(-speed * 0.07);
		vec2 lean = along * strength * (0.1 + 1.1 * smoothstep(0.25, 0.8, gust));
		// Each plant also trembles a little in its own time.
		float own = traits.z * 6.2831853;
		lean += vec2(sin(TIME * 2.1 + own), cos(TIME * 1.7 + own * 1.7)) * (0.025 + 0.05 * strength);
		lean *= sway;
		float pressed = 0.0;
		if (away < 80.0) {
			for (int i = 0; i < pusher_count; i++) {
				vec3 from = base - pushers[i].xyz;
				float radius = pushers[i].w + 0.45;
				float beside = length(from.xz);
				float near = (1.0 - smoothstep(0.35 * radius, radius, beside)) * (1.0 - smoothstep(pushers[i].w, pushers[i].w + 0.8, -from.y));
				lean += from.xz / max(beside, 0.05) * near * 1.3;
				pressed = max(pressed, near);
			}
		}
		// Bend over without getting longer.
		float bent = min(length(lean), 1.4);
		position.xz += lean / max(length(lean), 0.001) * sin(bent) * tall;
		position.y -= (1.0 - cos(bent) * (1.0 - 0.35 * pressed)) * tall;
	}
	world_pos = position;
	NORMAL = normalize((VIEW_MATRIX * vec4(world_normal, 0.0)).xyz);
	VERTEX = (VIEW_MATRIX * vec4(position, 1.0)).xyz;
}

// A thin, wandering line where the noise crosses its middle.
float hairline(vec2 at) {
	float n = texture(noise, at).r - 0.5;
	return 1.0 - smoothstep(0.0, 1.5, abs(n) / max(fwidth(n), 0.004));
}

void fragment() {
	vec3 color = mix(color_bottom, color_top, height);
	if (stone) {
		vec3 facet = normalize(world_normal);
		NORMAL = normalize((VIEW_MATRIX * vec4(facet, 0.0)).xyz);
		color = mix(color, color_desert * (0.75 + 0.5 * height), traits.y);
		color *= 0.85 + 0.3 * traits.z;
		if (traits.y > 0.5 && traits.z < 0.2) {   // one in five is cracked
			vec3 side = abs(facet);
			vec2 at = side.y > 0.6 ? model_pos.xz : (side.x > side.z ? model_pos.zy : model_pos.xy);
			color *= 1.0 - 0.6 * hairline(at * 0.12 + traits.z * 5.0) * (1.0 - smoothstep(15.0, 40.0, length(VERTEX)));
		}
		color = mix(color, color_snow, smoothstep(0.35, 0.6, traits.x) * smoothstep(0.45, 0.62, facet.y));
	} else {
		NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		color = mix(color, color_dry * (0.5 + 0.5 * height), traits.y * 0.75);
		color = mix(color, color_snow, traits.x * height * 0.5);
		color *= 0.88 + 0.24 * traits.z;
	}
	ALBEDO = color;
	ROUGHNESS = roughness;
	SPECULAR = 0.2;
	FOG = world_haze_at(world_pos);
}
