shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, shadows_disabled, cull_disabled, fog_disabled;
// The camera half in and half out of the water (Waterline): what lies below the water's surface on a
// small lens in front of the camera is seen through water, the rest as it is, with a soft line of
// water where the surface crosses the lens. Drawn last, over everything.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec4 plane = vec4(0.0, 1.0, 0.0, -10.0);   // the water's surface in view space: dot(xyz, p) + w, < 0 below
uniform float lens = 0.2;            // m: how far in front of the camera the (flat) lens is
uniform float density = 0.04;        // share of the light lost per metre in the water
uniform vec3 water_color = vec3(0.03, 0.17, 0.21);

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

void fragment() {
	vec4 toward = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 0.5, 1.0);
	vec3 ray = toward.xyz / toward.w;
	ray /= max(-ray.z, 1e-6);   // to the flat lens, as far in front of the camera everywhere
	float above = dot(plane.xyz, ray * lens) + plane.w;   // m above the surface at this point of the lens
	const float EDGE = 0.006;
	if (above > EDGE * 2.0) {
		discard;
	}
	// The line: water clinging to the lens, a little darker, and the picture bent across it.
	float line = 1.0 - smoothstep(0.0, EDGE * 2.0, abs(above));
	vec2 uv = SCREEN_UV + vec2(0.0, line * 0.006);
	vec4 scene = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, textureLod(depth_texture, uv, 0.0).r, 1.0);
	float far = abs(scene.w) > 1e-12 ? length(scene.xyz / scene.w) : 1e6;
	vec3 seen = textureLod(screen_texture, uv, 0.0).rgb;
	float under = 1.0 - smoothstep(-EDGE, EDGE, above);
	vec3 color = mix(seen * vec3(0.55, 0.85, 0.9), water_color, 1.0 - exp(-far * density));
	color = mix(color, water_color * 0.6, line * 0.5);
	ALBEDO = color;
	ALPHA = max(under, line * 0.7);
}
