shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, shadows_disabled, cull_disabled, fog_disabled;
// Adds the clouds (clouds.gdshader) to the picture: in front of what is behind them, hidden by what
// is nearer, and fading into the air with distance.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform sampler2D clouds : filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 sun_color = vec3(1.0);
uniform vec3 sky_color = vec3(0.5);
uniform float strength = 1.0;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

void fragment() {
	// A small blur takes away the grain of the steps.
	vec2 pixel = 1.0 / vec2(textureSize(clouds, 0));
	vec3 sum = vec3(0.0);
	float cover = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec4 c = textureLod(clouds, SCREEN_UV + vec2(float(x), float(y)) * pixel, 0.0);
			float weight = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0) / 16.0;
			sum += c.rgb * c.a * weight;
			cover += c.a * weight;
		}
	}
	if (cover < 0.003) {
		discard;
	}
	vec3 c = sum / cover;
	float away = c.b * 1000.0;
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_texture, SCREEN_UV).r, 1.0);
	float behind = abs(scene.w) > 1e-12 ? length(scene.xyz / scene.w) : 1e12;
	vec4 view_ray = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 0.5, 1.0);
	vec3 ray = normalize((INV_VIEW_MATRIX * vec4(view_ray.xyz / view_ray.w, 0.0)).xyz);
	vec3 at = world_view.xyz + ray * away;
	vec4 air = world_haze_at(at);
	vec3 color = (sun_color * c.r + sky_color * c.g) * light_at(up_at(at));
	ALBEDO = mix(color, air.rgb, air.a);
	ALPHA = cover * strength * (1.0 - 0.8 * air.a) * smoothstep(0.8, 1.2, behind / max(away, 1.0));
}
