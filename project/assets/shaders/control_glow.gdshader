shader_type spatial;
// What logic parts show besides their shape, in the world (ControlLook): in the colours of their
// corners, as vehicle.gdshader draws vehicles. What UV2.x marks (1) lights up by itself in
// `glow_color`, `glow` of the way: a dial's face, a lit bulb. Lit, its own colour gives way to it.

#include "res://assets/shaders/world_common.gdshaderinc"

instance uniform float glow = 0.0;
instance uniform vec3 glow_color = vec3(0.0);
// The part's own colours (ControlLook.show_colors()), which what UV2.y marks (1, 2) is drawn in.
instance uniform vec3 paint_1 = vec3(1.0);   // linear
instance uniform vec3 paint_2 = vec3(1.0);   // linear

varying vec3 world_pos;
varying float glows;
varying float slot;

// The colour of a corner: its own, or white tinted by the part's colour it takes.
vec3 painted(vec3 color) {
	return color * (slot > 1.5 ? paint_2 : slot > 0.5 ? paint_1 : vec3(1.0));
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	glows = UV2.x;
	slot = UV2.y;
}

void fragment() {
	float lit = clamp(glow, 0.0, 1.0) * glows;
	ALBEDO = painted(pow(COLOR.rgb, vec3(2.2))) * 0.68 * (1.0 - 0.85 * lit);
	EMISSION = glow_color * lit * 2.5;
	ROUGHNESS = 0.8;
	SPECULAR = 0.15;
	FOG = world_haze_at(world_pos);
}
