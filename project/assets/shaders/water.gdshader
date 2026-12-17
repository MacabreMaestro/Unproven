shader_type spatial;
render_mode depth_draw_always, cull_disabled, shadows_disabled;
// The sea: a disc that follows the camera (WorldView) out to the end of the view distance.
// What's below is seen bent through the ripples and gets darker with depth. Seen from below it is
// the bright, rippling underside of the surface.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 shallow_color : source_color = vec3(0.17, 0.36, 0.36);
uniform vec3 deep_color : source_color = vec3(0.025, 0.09, 0.14);
uniform float absorption = 0.16;        // per metre of water
uniform float refraction_strength = 0.03;
uniform sampler2D ripple_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float choppiness : hint_range(0.0, 1.0) = 0.25; // raised by the storm
uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

varying vec3 world_pos;

void vertex() {
	VERTEX *= vec3(world_haze.y * 1.1, 1.0, world_haze.y * 1.1);
	if (world_haze.w > 0.5) {
		VERTEX.xz *= 2000.0 / (world_haze.y * 1.1);
	}
	VERTEX.y = -curvature_drop(length(VERTEX.xz));
	NORMAL = vec3(0.0, 1.0, 0.0);
	TANGENT = vec3(1.0, 0.0, 0.0);
	BINORMAL = vec3(0.0, 0.0, -1.0);
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float distance_flat = length(world_pos.xz - world_view.xz);
	vec2 drift = vec2(TIME * 0.04, TIME * 0.024);
	vec3 near = mix(texture(ripple_normal, world_pos.xz * (4.0 / 64.0) + drift).rgb,
			texture(ripple_normal, world_pos.xz * (7.0 / 64.0) - drift.yx).rgb, 0.5);
	vec3 far = mix(texture(ripple_normal, world_pos.xz * (3.0 / 1024.0) + drift * 0.1).rgb,
			texture(ripple_normal, world_pos.xz * (11.0 / 1024.0) - drift.yx * 0.2).rgb, 0.5);
	vec3 encoded = mix(near, far, smoothstep(60.0, 700.0, distance_flat) * 0.8 + 0.1);
	vec2 ripple = encoded.xy * 2.0 - 1.0;
	float strength = mix(0.35, 1.3, choppiness) * mix(1.0, 0.45, smoothstep(300.0, 4000.0, distance_flat));
	vec3 world_normal = normalize(vec3(ripple.x * strength, 1.0, ripple.y * strength));
	bool below = !FRONT_FACING;
	NORMAL = normalize((VIEW_MATRIX * vec4(below ? -world_normal : world_normal, 0.0)).xyz);

	vec2 uv = clamp(SCREEN_UV + ripple * refraction_strength * (0.5 + choppiness), vec2(0.001), vec2(0.999));
	vec4 behind_view = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, texture(depth_texture, uv).r, 1.0);
	behind_view.xyz /= behind_view.w;
	if (behind_view.z > VERTEX.z) {   // in front of the water: don't bend it
		uv = SCREEN_UV;
		behind_view = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, texture(depth_texture, uv).r, 1.0);
		behind_view.xyz /= behind_view.w;
	}
	vec3 behind = textureLod(screen_texture, uv, 0.0).rgb;

	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ROUGHNESS = mix(0.06, 0.2, max(choppiness, smoothstep(200.0, 5000.0, distance_flat)));
	if (below) {
		// Straight up you look out; at a flat angle the surface mirrors the deep.
		EMISSION = mix(world_water_color, behind * vec3(0.75, 0.95, 0.95), smoothstep(0.35, 0.75, facing));
		SPECULAR = 0.0;
	} else {
		float depth = max(0.0, VERTEX.z - behind_view.z);
		float clear = exp(-absorption * depth);
		float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.02, 1.0);
		vec3 tint = mix(deep_color, shallow_color, exp(-depth * 0.06)) * daylight;
		vec3 color = mix(tint, behind * mix(vec3(1.0), shallow_color * 2.0, 1.0 - clear), clear);
		float foam = (1.0 - smoothstep(0.0, 0.5, depth + ripple.x * 0.8)) * 0.45 * daylight;
		float fresnel = 0.02 + 0.98 * pow(1.0 - facing, 5.0);
		EMISSION = (color + foam) * (1.0 - fresnel);
		SPECULAR = 0.5;
	}
	FOG = world_haze_at(world_pos);
}
