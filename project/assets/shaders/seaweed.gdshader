shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Seagrass and weeds on the floor of seas and lakes (src/core/worldgen/scatter.h). They stand up by
// themselves and sway in slow swells that roll over the floor, and bend away from whatever swims by.
// UV.y = height. INSTANCE_CUSTOM: snow, desert, chance, rock (each 0..1).

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/plant.gdshaderinc"

uniform vec3 color_bottom : source_color = vec3(0.07, 0.17, 0.08);
uniform vec3 color_top : source_color = vec3(0.26, 0.47, 0.2);
uniform float limp = 1.0;   // how far the swell carries its top

varying vec3 world_pos;
varying vec3 facing;
varying float height;
varying float chance;

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y);
	float keep = plant_size(flat_at, INSTANCE_CUSTOM.w);
	height = clamp(UV.y, 0.0, 1.0);
	chance = INSTANCE_CUSTOM.z;
	vec3 point = (MODEL_MATRIX * vec4(VERTEX * keep, 0.0)).xyz;
	float tall = length(MODEL_MATRIX[1].xyz) * keep;
	// A swell washes to and fro over whole meadows; the tops follow later than the feet, so a wave
	// runs up every leaf. Broad eddies break it up and turn it.
	float time = world_state.x;
	float eddy = textureLod(noise, flat_at * (1.0 / 96.0) + time * 0.004, 1.0).r;
	float phase = dot(flat_at, vec2(0.13, 0.08)) + eddy * 5.0 + chance * 1.2;
	float turn = eddy * 4.0;
	vec2 along = vec2(cos(turn), sin(turn));
	float wash = sin(time * 0.75 - height * 1.7 + phase) * 0.45 + 0.18;
	vec2 lean = along * wash + vec2(-along.y, along.x) * sin(time * 1.3 - height * 2.6 + phase * 1.7) * 0.16;
	lean = lean * limp * height + pushed_aside(flat_at, base).xy * 1.3 * height;
	float bent = min(length(lean), 1.2);
	point.xz += lean / max(length(lean), 0.001) * sin(bent) * height * tall;
	point.y -= (1.0 - cos(bent)) * height * tall;
	facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	world_pos = base + point;
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
}

void fragment() {
	vec3 color = mix(color_bottom, color_top, height) * (0.8 + 0.4 * chance);
	color *= 0.85 + 0.3 * abs(facing.x);   // faces stand apart
	ALBEDO = color;
	BACKLIGHT = color * 0.6;
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(facing * 0.4 + vec3(0.0, 1.0, 0.0)), 0.0)).xyz);
	FOG = world_haze_at(world_pos);
}
