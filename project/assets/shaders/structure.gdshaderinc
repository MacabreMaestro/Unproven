// What all layers of structures share (UnpStructureView): distances, colours, light at night.
// INSTANCE_CUSTOM: x = row of the palette + 256 * nation, y = seconds since the engine started when it began
// to rise (> 0) or to fall (< 0), 0: it stands; z = kind + its own number 0..1; w = when it was put there, to
// fade in. COLOR.r * 255 = Slot (structure_kit.h).

#include "res://assets/shaders/world_common.gdshaderinc"

const int PRIMARY = 0;
const int SECONDARY = 1;
const int TRIM = 2;
const int ROOF = 3;
const int ACCENT = 4;
const int GLASS = 5;
const int METAL = 6;
const int CONCRETE = 7;
const int DARK = 8;
const int WOOD = 9;
const int EARTH = 10;
const int LAMP = 11;
const int CANVAS = 12;
const int SIGN = 13;
const vec3 LIT_COLOR = vec3(1.0, 0.5, 0.14);   // windows at night

uniform vec4 reaches[64];          // for each kind: detailed up to x, in large shapes up to y, as blocks up to z metres; w = size
uniform float view_scale = 1.0;    // everything that much further (zoom, settings)
uniform sampler2D palette : source_color, filter_nearest;
uniform sampler2D noise : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;   // while it rains

vec3 palette_color(float row, int slot) {
	return texelFetch(palette, ivec2(slot, int(mod(row, 256.0) + 0.5)), 0).rgb;
}

// Camera to where it stands, as the layers are chosen by.
float structure_distance(vec2 flat_at) {
	return length(vec2(distance(flat_at, world_place.xz), world_place.y)) / view_scale;
}

float put_there(float since) {
	return smoothstep(0.0, 0.6, world_ticks - since);
}

// 0..1, how dark it is out: when lamps are lit.
float night_at(vec3 position) {
	return 1.0 - smoothstep(0.05, 0.3, light_there(up_at(position)));
}

// Any surface up close: a little of its grain, gone before it could flicker. `at`: metres.
float grain_at(vec2 at, float away, float upto) {
	return away < upto ? mix(texture(noise, at).r - 0.5, 0.0, smoothstep(upto * 0.5, upto, away)) : 0.0;
}

// How much a line of half `wide` at 0 covers a pixel `pixel` wide, at a place `off` from it.
float line_at(float off, float wide, float pixel) {
	return clamp((wide + pixel * 0.5 - abs(off)) / max(pixel, 1e-5), 0.0, 1.0) * min(1.0, 2.0 * wide / max(pixel, 1e-5) + step(pixel, wide));
}
