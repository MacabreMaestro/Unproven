shader_type spatial;
render_mode depth_draw_always, cull_disabled;
// Lake water: screen-space refraction (the bottom is seen bent through animated ripples),
// depth-based absorption, Fresnel reflection and sky/sun reflections via SSR.

uniform vec3 shallow_color : source_color = vec3(0.17, 0.32, 0.33);
uniform vec3 deep_color : source_color = vec3(0.03, 0.08, 0.12);
uniform float absorption = 0.35;        // per metre of water
uniform float refraction_strength = 0.035;
uniform sampler2D ripple_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float ripple_speed = 0.04;
uniform float choppiness : hint_range(0.0, 1.0) = 0.25; // raised by the storm
uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv_a = world_pos.xz * 0.06 + vec2(TIME * ripple_speed, TIME * ripple_speed * 0.6);
	vec2 uv_b = world_pos.xz * 0.11 - vec2(TIME * ripple_speed * 0.7, -TIME * ripple_speed);
	// Two scrolling ripple layers (encoded 0..1 normal maps), averaged.
	vec3 encoded = mix(texture(ripple_normal, uv_a).rgb, texture(ripple_normal, uv_b).rgb, 0.5);
	NORMAL_MAP = encoded;
	NORMAL_MAP_DEPTH = mix(0.35, 1.4, choppiness);
	vec2 ripple = encoded.xy * 2.0 - 1.0;

	// Refract: sample the scene behind the surface with a ripple-driven offset.
	vec2 offset = ripple * refraction_strength * (0.5 + choppiness);
	vec2 refracted_uv = clamp(SCREEN_UV + offset, vec2(0.001), vec2(0.999));
	float scene_depth = texture(depth_texture, refracted_uv).r;
	vec4 scene_view = INV_PROJECTION_MATRIX * vec4(refracted_uv * 2.0 - 1.0, scene_depth, 1.0);
	scene_view.xyz /= scene_view.w;
	// Water thickness behind this pixel (view space looks down -z).
	float water_depth = max(0.0, VERTEX.z - scene_view.z);
	// Don't refract things in front of the water.
	if (scene_view.z > VERTEX.z) {
		refracted_uv = SCREEN_UV;
	}

	float transmittance = exp(-absorption * water_depth);
	vec3 behind = texture(screen_texture, refracted_uv).rgb;
	vec3 tint = mix(deep_color, shallow_color, transmittance);
	vec3 color = mix(tint, behind * mix(vec3(1.0), shallow_color * 2.2, 0.5), transmittance);

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALBEDO = vec3(0.0);
	EMISSION = color * (1.0 - fresnel * 0.6);
	METALLIC = 0.0;
	SPECULAR = 0.6;
	ROUGHNESS = mix(0.04, 0.15, choppiness);
}
