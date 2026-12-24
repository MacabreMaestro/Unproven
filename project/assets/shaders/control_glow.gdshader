shader_type spatial;
// What logic parts show besides their shape, in the world (ControlLook): in the colours of their
// corners, as vehicle.gdshader draws vehicles. What UV2.x marks (1) lights up by itself in
// `glow_color`, `glow` of the way: a dial's face, a lit bulb. Lit, its own colour gives way to it.

#include "res://assets/shaders/world_common.gdshaderinc"

instance uniform float glow = 0.0;
instance uniform vec3 glow_color = vec3(0.0);

varying vec3 world_pos;
varying float glows;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	glows = UV2.x;
}

void fragment() {
	float lit = clamp(glow, 0.0, 1.0) * glows;
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * 0.68 * (1.0 - 0.85 * lit);
	EMISSION = glow_color * lit * 2.5;
	ROUGHNESS = 0.8;
	SPECULAR = 0.15;
	FOG = world_haze_at(world_pos);
}
