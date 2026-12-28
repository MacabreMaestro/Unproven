shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;
// The glass a lamp shines through (a light's dome, an indicator's lens, a bulb's glass) and a dial's
// face, in the world (ControlLook): in the colour of its corners while off, see-through as much as
// their alpha says (a dial's face not at all). What UV.x marks (1) lights up by itself in
// `glow_color`, `glow` of the way, and is then nearly opaque. Plain on purpose: not a window.

#include "res://assets/shaders/world_common.gdshaderinc"

instance uniform float glow = 0.0;
instance uniform vec3 glow_color = vec3(0.0);   // linear

varying vec3 world_pos;
varying float glows;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	glows = UV.x;
}

void fragment() {
	float lit = clamp(glow, 0.0, 1.0) * glows;
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * 0.68 * (1.0 - 0.85 * lit);
	EMISSION = glow_color * lit * 2.5;
	ALPHA = mix(COLOR.a, 0.94, lit);
	ROUGHNESS = 0.2;
	SPECULAR = 0.5;
	FOG = world_haze_at(world_pos);
}
