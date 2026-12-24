shader_type spatial;
// What moves on knobs, dials, switches and sliders, and a light's bulb (ControlLook): in the colours
// of their corners, as vehicle.gdshader draws vehicles. What UV2.x marks (1) glows by itself, `glow`
// of the way to full, in `glow_color`: a dial's pointer, a knob's line, a lit bulb.

#include "res://assets/shaders/world_common.gdshaderinc"

instance uniform float glow = 0.0;
instance uniform vec3 glow_color = vec3(1.0, 0.86, 0.62);

varying vec3 world_pos;
varying float glows;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	glows = UV2.x;
}

void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * 0.68;
	EMISSION = glow_color * clamp(glow, 0.0, 1.0) * glows * 2.5;
	ROUGHNESS = 0.8;
	SPECULAR = 0.15;
	FOG = world_haze_at(world_pos);
}
