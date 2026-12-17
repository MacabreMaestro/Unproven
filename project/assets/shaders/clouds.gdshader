shader_type canvas_item;
render_mode blend_disabled, unshaded;
// Clouds as real shapes: a layer around the planet (cloud_layer.gd) that the view passes through
// in small steps. Drawn at a fraction of the screen's size; clouds_on_screen.gdshader adds them to
// the picture. Writes: light from the sun, light from the sky, distance (km), cover.
//
// Where clouds are follows from the world's seed and its clock alone, so everybody sees the same.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform sampler2D cover_map : filter_linear_mipmap, repeat_enable;
uniform sampler3D billows : filter_linear, repeat_enable;
uniform mat3 view_to_local = mat3(1.0);  // local: around the camera's place, +y up
uniform vec2 view_slope = vec2(1.0);     // tangent of half the view's angles
uniform float eye = 2.0;                 // altitude of the camera
uniform vec3 sun = vec3(0.0, 1.0, 0.0);  // local direction
uniform vec2 at_period = vec2(0.0);      // the camera's place, in periods of the cover
uniform vec2 at_side = vec2(0.0);        // the same in sides of the map
uniform float period = 65536.0;          // metres
uniform float side = 225000.0;
uniform vec2 drift = vec2(0.0);          // periods
uniform float share : hint_range(0.0, 1.0) = 0.35;   // of the sky that is covered
uniform float bottom = 1500.0;
uniform float top = 3300.0;
uniform int steps = 28;
uniform float pixel_angle = 0.004;

const float THICKNESS = 0.011;           // light lost per metre of full cloud

// Distance to the shell at this altitude: near and far crossing; x > y = never.
vec2 crossings(float sine, float altitude) {
	float b = (PLANET_RADIUS + eye) * sine;
	float c = (eye - altitude) * (2.0 * PLANET_RADIUS + eye + altitude);
	float d = b * b - c;
	if (d < 0.0) {
		return vec2(1.0, -1.0);
	}
	float q = b > 0.0 ? -b - sqrt(d) : -b + sqrt(d);   // the larger one, without losing digits
	float other = abs(q) > 0.001 ? c / q : 0.0;
	return vec2(min(q, other), max(q, other));
}

// `level` 0..1 from the bottom of the layer to its top.
float density(vec2 flat_at, float level, float away, bool fine) {
	float blur = log2(max(away * pixel_angle / (period / 512.0), 1.0));
	vec2 uv = at_period + flat_at / period;
	float cover = 0.5 * (textureLod(cover_map, uv + drift, blur).r + textureLod(cover_map, uv - drift, blur).r);
	// Whole regions are cloudier or clearer.
	float region = textureLod(cover_map, at_side + flat_at / side, 0.0).r;
	float here = clamp(share + (region - 0.5) * 1.4 * min(share, 1.0 - share), 0.0, 1.0);
	float edge = here < 0.5 ? 1.0 - sqrt(here * 0.5) : sqrt((1.0 - here) * 0.5);
	float body = smoothstep(edge, edge + 0.2, cover);
	if (body <= 0.0) {
		return 0.0;
	}
	float height = mix(0.22, 1.0, body);
	float shape = body * smoothstep(0.0, 0.07, level) * (1.0 - smoothstep(height * 0.45, height, level));
	if (fine && shape > 0.0) {
		vec3 p = vec3(uv.x * 16.0, level * (top - bottom) * 16.0 / period, uv.y * 16.0);
		float lumps = textureLod(billows, p, 0.0).r;
		shape = smoothstep(0.0, 0.55, shape - (1.0 - lumps) * mix(0.35, 0.75, level) * (1.0 - 0.6 * body));
	}
	return shape;
}

void fragment() {
	vec3 ray = view_to_local * normalize(vec3((UV.x * 2.0 - 1.0) * view_slope.x, (1.0 - UV.y * 2.0) * view_slope.y, -1.0));
	float sine = ray.y;
	vec2 low = crossings(sine, bottom);
	vec2 high = crossings(sine, top);
	vec2 ground = crossings(sine, 0.0);
	bool hits_ground = ground.x < ground.y && ground.y > 0.0;
	float from = 0.0;
	float to = -1.0;
	if (eye < bottom) {
		if (!hits_ground) {
			from = low.y;
			to = high.y;
		}
	} else if (high.x < high.y && high.y > 0.0) {
		from = eye > top ? high.x : 0.0;
		to = low.x < low.y && low.y > 0.0 ? low.x : high.y;
	}
	vec4 result = vec4(0.0);
	float reach = 160000.0 + eye * 3.0;
	if (to > from && from < reach) {
		to = min(to, min(reach, from + 45000.0));
		float step_ = (to - from) / float(steps);
		// Every pixel starts a little differently, so the steps don't show as layers.
		float start = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
		float through = 1.0;
		float seen = 0.0;
		float halo = 0.75 + 1.1 * pow(max(dot(ray, sun), 0.0), 10.0);
		float curve = (1.0 - sine * sine) / (2.0 * (PLANET_RADIUS + eye));
		float shrink = PLANET_RADIUS / (PLANET_RADIUS + eye);
		// Long steps through clear air. Where one ends up in a cloud, it goes back to the cloud's
		// edge and on in short steps that grow: that keeps the shapes smooth from any distance.
		float t = from + start * step_;
		float stride = step_;
		bool clear = true;
		for (int i = 0; i < steps + 12 && t < to; i++, t += stride) {
			float level = (eye + t * sine + t * t * curve - bottom) / (top - bottom);
			vec2 flat_at = ray.xz * t * shrink;
			float d = level <= 0.0 || level >= 1.0 ? 0.0 : density(flat_at, level, t, true);
			if (d <= 0.001) {
				stride = step_;
				clear = true;
				continue;
			}
			if (clear) {
				clear = false;
				float outside = max(t - step_, from);
				for (int k = 0; k < 5; k++) {
					float middle = 0.5 * (outside + t);
					float l = (eye + middle * sine + middle * middle * curve - bottom) / (top - bottom);
					if (density(ray.xz * middle * shrink, l, middle, true) > 0.001) {
						t = middle;
					} else {
						outside = middle;
					}
				}
				stride = min(step_, 45.0);
				continue;
			}
			stride = min(step_, stride * 1.5);
			// How much cloud is between here and the sun.
			float above = density(flat_at + sun.xz * 160.0, level + sun.y * 160.0 / (top - bottom), t, true) * 220.0
					+ density(flat_at + sun.xz * 480.0, level + sun.y * 480.0 / (top - bottom), t, false) * 420.0;
			float lit = exp(-above * THICKNESS * 0.75) * 0.8 + 0.2 * exp(-above * THICKNESS * 0.12);
			float stay = exp(-d * THICKNESS * stride);
			float part = through * (1.0 - stay);
			result.r += part * lit * halo;
			result.g += part * mix(0.55, 1.0, level);
			result.b += part * t;
			seen += part;
			through *= stay;
			if (through < 0.02) {
				break;
			}
		}
		result.rgb /= max(seen, 0.001);
		result.b *= 0.001;
		result.a = seen * (1.0 - smoothstep(0.75 * reach, reach, from));
	}
	COLOR = result;
}
