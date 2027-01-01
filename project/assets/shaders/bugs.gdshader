shader_type spatial;
// A small cloud of bugs hovering over a place (Bugs): one mesh of a few squares for each cloud, every
// bug's way worked out here, so a cloud costs one instance. They drift about slowly, dart, and jitter.
// A few of them are glow-bugs, more at night: a dim point of light that comes and goes.
// UV2.x: which bug of the cloud, 0..1. INSTANCE_CUSTOM: a random number, how many of them there are
// 0..1, how many of those glow 0..1, how wide the cloud is (metres).
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, skip_vertex_transform;

#include "res://assets/shaders/world_common.gdshaderinc"

uniform float clock = 0.0;          // seconds, starts over after `TURN`; stands still when the world does
uniform float seen_to = 42.0;       // metres

const float TURN = 600.0;           // as Bugs.TURN

varying float strength;
varying float glows;
varying float air;

float random(vec2 n) {
	return fract(sin(dot(n, vec2(12.9898, 78.233))) * 43758.5453);
}

// A way that turns about `often` times a second, -1..1; starts over with the clock.
vec3 wander(float own, float often) {
	float t = clock * often;
	float i = floor(t);
	float f = t - i;
	f = f * f * (3.0 - 2.0 * f);
	float next = mod(i + 1.0, TURN * often);
	vec3 a = vec3(random(vec2(i, own)), random(vec2(i, own + 3.7)), random(vec2(i, own + 8.1)));
	vec3 b = vec3(random(vec2(next, own)), random(vec2(next, own + 3.7)), random(vec2(next, own + 8.1)));
	return mix(a, b, f) * 2.0 - 1.0;
}

void vertex() {
	float own = UV2.x * 61.0 + INSTANCE_CUSTOM.x * 97.0;
	float lot = random(vec2(own, 1.3));
	float wide = INSTANCE_CUSTOM.w;
	vec3 centre = MODEL_MATRIX[3].xyz;
	float seems = distance(centre, CAMERA_POSITION_WORLD) * 1.3 / PROJECTION_MATRIX[1][1];   // nearer when zooming
	strength = (1.0 - smoothstep(seen_to * 0.6, seen_to, seems)) * step(UV2.x, INSTANCE_CUSTOM.y - 0.001);
	if (strength <= 0.0) {
		POSITION = vec4(0.0, 0.0, 2.0, 1.0);   // out of sight
	} else {
		glows = step(lot, INSTANCE_CUSTOM.z);
		vec3 off = (vec3(random(vec2(own, 5.1)), random(vec2(own, 6.7)), random(vec2(own, 9.2))) * 2.0 - 1.0) * wide * 0.55;
		// Glow-bugs drift; the others dart and shiver.
		off += wander(own, 0.5) * wide * 0.5 + wander(own + 20.0, 2.0) * mix(0.28, 0.1, glows) + wander(own + 40.0, 8.0) * mix(0.07, 0.015, glows);
		vec3 at = centre + mat3(MODEL_MATRIX) * (off * vec3(1.0, 0.6, 1.0));
		float away = distance(at, CAMERA_POSITION_WORLD);
		float pixel = 2.0 * away / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
		// The square: a bug's body, or the light around a glow-bug. Never less than a pixel, but fainter.
		float size = mix(mix(0.005, 0.009, lot), 0.04, glows);
		float drawn = max(size, pixel * mix(0.9, 2.6, glows));
		strength *= mix(sqrt(size / drawn), min(1.0, 0.25 + size / drawn), glows) * smoothstep(0.12, 0.4, away);
		float pulse = clock * 0.2 + random(vec2(own, 2.2));   // lit for a while every five seconds
		pulse = smoothstep(0.0, 0.18, fract(pulse)) * (1.0 - smoothstep(0.35, 0.6, fract(pulse)));
		strength *= mix(1.0, pulse, glows);
		air = 1.0 - world_haze_at(at).a;
		at += (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y) * drawn;
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
	}
}

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float body = 1.0 - smoothstep(0.55, 1.0, r);
	float point = 1.0 - smoothstep(0.1, 0.3, r);
	float around = max(1.0 - r, 0.0);
	float light = point + 0.22 * around * around;
	ALBEDO = mix(vec3(0.0), vec3(0.62, 0.95, 0.2), glows);
	ALPHA = clamp(mix(body * 0.9, 0.0, glows) * strength * air, 0.0, 1.0);
	PREMUL_ALPHA_FACTOR = clamp(mix(0.0, light, glows) * strength * air, 0.0, 1.0);   // light adds to what is behind it
}
