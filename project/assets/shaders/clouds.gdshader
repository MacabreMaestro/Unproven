shader_type canvas_item;
render_mode blend_disabled, unshaded;
// Clouds as real shapes around the planet (cloud_layer.gd), drawn at a fraction of the screen's
// size; clouds_on_screen.gdshader adds them to the picture. Four parts:
//   the low layer, which the view passes through in small steps; far away it is a flat picture;
//   storm clouds, towers up to ten kilometres high that spread out at the top;
//   the rain below them, as grey sheets you can see from far away.
//   thin clouds high up, drawn out along the wind where it is strong.
// Writes: light from the sun, light from the sky, distance (km), cover.
//
// Where everything is follows from the world's seed, clock and weather settings alone, so
// everybody sees the same.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/cloud_cover.gdshaderinc"

uniform sampler3D billows : filter_linear, repeat_enable;
uniform mat3 view_to_local = mat3(1.0);  // local: around the camera's place, +y up
uniform vec2 view_slope = vec2(1.0);     // tangent of half the view's angles
uniform float eye = 2.0;                 // altitude of the camera
uniform vec3 sun = vec3(0.0, 1.0, 0.0);  // local direction
uniform float time = 0.0;                // seconds, for the falling rain
uniform int steps = 28;
uniform float pixel_angle = 0.004;
// What the frame before saw (the other picture, cloud_layer.gd: _draw_in_turn) and how it was drawn.
uniform sampler2D history : filter_linear, repeat_disable;
uniform float history_share = 0.0;
uniform mat3 last_view_to_local = mat3(1.0);
uniform vec2 last_slope = vec2(1.0);
uniform vec3 last_offset = vec3(0.0);    // where the camera was, from where it is (local, metres)
uniform vec2 jitter = vec2(0.0);         // where in its pixel the ray goes through this time
uniform float frame_offset = 0.0;        // and where it starts

const float THICKNESS = 0.011;           // light lost per metre of full cloud
const float HIGH = 8500.0;
const float STORM_TOP = 10500.0;         // of the highest towers
const float FLAT_FROM = 40000.0;         // distance from which the low layer is flat
const float FLAT_TO = 60000.0;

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

float lumps_at(vec2 flat_at, float altitude, float scale) {
	return textureLod(billows, vec3(broad_at.x + flat_at.x * broad_turns, altitude * broad_turns, broad_at.y + flat_at.y * broad_turns) * scale, 0.0).r;
}

// The same, fading to plain grey where its lumps are smaller than a pixel: drawn there they would
// flicker from pixel to pixel and look like woven cloth. `away`: metres from the camera.
float lumps_seen(vec2 flat_at, float altitude, float scale, float away) {
	float texel = 1.0 / (broad_turns * scale * 64.0);
	float keep = 1.0 - smoothstep(0.5, 1.2, away * pixel_angle / texel);
	return keep > 0.0 ? mix(0.5, lumps_at(flat_at, altitude, scale), keep) : 0.5;
}

// The low layer. `level` 0..1 from its bottom to its top.
float low_cloud(vec2 flat_at, float level, float away, float share) {
	if (level <= 0.0 || level >= 1.0) {
		return 0.0;
	}
	vec2 body_depth = cloud_body_depth(flat_at, share, log2(max(away * pixel_angle * broad_turns * 512.0, 1.0)));
	float body = body_depth.x;
	if (body <= 0.0) {
		return 0.0;
	}
	// Low at the edges, rising toward the middle: domes and heaps, tall only in the middle of a
	// big cloud, not columns with steep sides.
	float height = mix(0.18, 1.0, body_depth.y * body_depth.y);
	float shape = body * smoothstep(0.0, 0.07, level) * (1.0 - smoothstep(height * 0.45, height, level));
	if (shape > 0.0) {
		float altitude = level * (CLOUD_TOP - CLOUD_BOTTOM);
		float lumps = lumps_seen(flat_at, altitude, 16.0, away);
		lumps = mix(lumps, lumps_seen(flat_at, altitude, 53.0, away), 0.42);
		shape = smoothstep(0.0, 0.55, shape - (1.0 - lumps) * mix(0.35, 0.75, level) * (1.0 - 0.6 * body));
	}
	return shape;
}

// What kind of storm cloud grows here: x how far its top spreads, y how slim and tall it is; 0..1.
// A slow pattern that travels with the weather, so every storm keeps its own shape.
vec2 storm_kind(vec2 flat_at) {
	vec2 at = (broad_at + flat_at * broad_turns) * 0.6;
	return smoothstep(vec2(0.4), vec2(0.6), vec2(textureLod(cover_map, at + vec2(0.13, 0.71), 3.0).r,
			textureLod(cover_map, at * 0.8 + vec2(0.52, 0.29), 3.0).r));
}

// Heavier storms rise higher; slim ones a little more.
float storm_top(vec4 weather, vec2 kind) {
	return mix(3800.0, STORM_TOP, weather.a * mix(0.85, 1.0, kind.y));
}

// A storm's cloud: anything from a narrow pillar to a mushroom with a wide, flat top.
float storm_cloud(vec2 flat_at, float altitude, vec4 weather, float away) {
	if (weather.b < 0.02 || altitude <= CLOUD_BOTTOM) {
		return 0.0;
	}
	vec2 kind = storm_kind(flat_at);
	float q = (altitude - CLOUD_BOTTOM) / (storm_top(weather, kind) - CLOUD_BOTTOM);
	if (q >= 1.0) {
		return 0.0;
	}
	float spread = kind.x * smoothstep(0.35, 0.8, weather.a);   // only big storms have anvils
	float waist = mix(0.12, 0.42, kind.y);
	float edge = 0.2 + waist * smoothstep(0.0, 0.35, q) - (0.1 + 0.32 * spread) * smoothstep(0.6, 0.86, q);
	float lumps = lumps_seen(flat_at, altitude, 9.0, away) * 0.62 + lumps_seen(flat_at, altitude, 23.0, away) * 0.38;
	float shape = weather.b + (lumps - 0.5) * 0.8 * smoothstep(0.02, 0.25, weather.b);
	return smoothstep(edge, edge + 0.14, shape) * smoothstep(0.0, 0.05, q) * (1.0 - smoothstep(mix(0.82, 0.93, spread), 1.0, q));
}

// `over` in front of `under`.
vec4 combine(vec4 over, vec4 under) {
	float rest = under.a * (1.0 - over.a);
	float cover = over.a + rest;
	return cover > 0.001 ? vec4((over.rgb * over.a + under.rgb * rest) / cover, cover) : vec4(0.0);
}

vec4 low_layer(vec3 ray, float from, float to, float start, float reach, float halo) {
	float curve = (1.0 - ray.y * ray.y) / (2.0 * (PLANET_RADIUS + eye));
	float shrink = PLANET_RADIUS / (PLANET_RADIUS + eye);
	float fade = 1.0 - smoothstep(0.75 * reach, reach, from);
	float flat_share = smoothstep(FLAT_FROM, FLAT_TO, from);
	vec4 far = vec4(0.0);
	if (flat_share > 0.0) {
		// Looking flat through the layer one sees more of it than from above.
		float t = mix(from, min(to, from + 12000.0), 0.35);
		vec2 flat_at = ray.xz * t * shrink;
		vec4 weather = weather_near(flat_at, 0.0);
		float body = cloud_body(flat_at, weather.r, log2(max(t * pixel_angle * broad_turns * 1536.0, 1.0)));
		float cover = 1.0 - pow(1.0 - min(body * 0.95, 0.95), 1.0 + 0.6 * (1.0 - abs(ray.y)));
		far = vec4((0.75 - 0.35 * body) * halo, (0.95 - 0.2 * body) * (1.0 - 0.5 * weather.g), t, cover);
	}
	if (flat_share >= 1.0) {
		return far * vec4(1.0, 1.0, 1.0, fade);
	}
	to = min(to, min(reach, from + 45000.0));
	float step_ = (to - from) / float(steps);
	float through = 1.0;
	float seen = 0.0;
	vec3 sum = vec3(0.0);
	// Long steps through clear air. Where one ends up in a cloud, it goes back to the cloud's
	// edge and on in short steps that grow: that keeps the shapes smooth from any distance.
	float t = from + start * step_;
	float stride = step_;
	bool clear = true;
	float folds = 1.0;   // an overcast sky isn't one even grey
	for (int i = 0; i < steps + 12 && t < to; i++, t += stride) {
		float level = (eye + t * ray.y + t * t * curve - CLOUD_BOTTOM) / (CLOUD_TOP - CLOUD_BOTTOM);
		vec2 flat_at = ray.xz * t * shrink;
		vec4 weather = weather_near(flat_at, 0.0);
		float d = low_cloud(flat_at, level, t, weather.r);
		if (d <= 0.001) {
			stride = step_;
			clear = true;
			continue;
		}
		if (clear) {
			clear = false;
			float outside = max(t - step_, from);
			for (int k = 0; k < 8; k++) {
				float middle = 0.5 * (outside + t);
				float l = (eye + middle * ray.y + middle * middle * curve - CLOUD_BOTTOM) / (CLOUD_TOP - CLOUD_BOTTOM);
				if (low_cloud(ray.xz * middle * shrink, l, middle, weather.r) > 0.001) {
					t = middle;
				} else {
					outside = middle;
				}
			}
			stride = min(step_, 45.0);
			vec2 fold = (broad_at + ray.xz * t * shrink * broad_turns) * 7.0;
			folds = 1.0 + (textureLod(cover_map, fold, 1.0).r - 0.5) * 2.0 * weather.r;
			continue;
		}
		stride = min(step_, stride * 1.5);
		// How much cloud is between here and the sun.
		float above = low_cloud(flat_at + sun.xz * 160.0, level + sun.y * 160.0 / (CLOUD_TOP - CLOUD_BOTTOM), t, weather.r) * 220.0
				+ low_cloud(flat_at + sun.xz * 480.0, level + sun.y * 480.0 / (CLOUD_TOP - CLOUD_BOTTOM), t, weather.r) * 420.0;
		float lit = exp(-above * THICKNESS * 0.75) * 0.8 + 0.2 * exp(-above * THICKNESS * 0.12);
		float stay = exp(-d * THICKNESS * stride);
		float part = through * (1.0 - stay);
		sum += part * vec3(lit * halo * (1.0 - 0.8 * weather.b), folds * mix(0.55, 1.0, level) * (1.0 - 0.5 * max(weather.g, weather.b)), t);
		seen += part;
		through *= stay;
		if (through < 0.02) {
			break;
		}
	}
	vec4 near = mix(vec4(sum / max(seen, 0.001), seen), far, flat_share);
	near.a *= fade;
	return near;
}

// Storm clouds and the rain under them, in steps that grow with distance and are longer where the
// weather is fine.
vec4 storms(vec3 ray, float from, float to, float start, float halo) {
	float curve = (1.0 - ray.y * ray.y) / (2.0 * (PLANET_RADIUS + eye));
	float shrink = PLANET_RADIUS / (PLANET_RADIUS + eye);
	float through = 1.0;
	float seen = 0.0;
	vec3 sum = vec3(0.0);
	bool clear = true;
	float pixel = weather_extent / float(textureSize(weather_map, 0).x);
	float last = from;
	float fine = 1.6 / float(steps);
	float stride = 300.0 + from * fine;
	float t = from + start * stride;
	for (int i = 0; i < steps * 2 && t < to; i++, t += stride) {
		float altitude = eye + t * ray.y + t * t * curve;
		vec2 flat_at = ray.xz * t * shrink;
		vec4 weather = weather_near(flat_at, max(log2(stride / pixel) - 1.0, 0.0));
		bool fair = weather_near(flat_at, 2.0).b < 0.004;
		stride = 300.0 + t * fine * (fair ? 2.5 : 1.0);
		if (fair) {
			clear = true;
			last = t;
			continue;
		}
		float d = 0.0;
		if (altitude < CLOUD_BOTTOM + 300.0) {
			if (weather.g > 0.01 && altitude > -50.0) {
				// Wavy curtains: stretched from top to bottom, drifting down.
				float across = dot(flat_at, vec2(-ray.z, ray.x)) + t * 0.15;
				float curtain = textureLod(cover_map, vec2(across / 11000.0, altitude / 26000.0 + time / 400.0), 1.0).r * 0.6
						+ textureLod(cover_map, vec2(across / 3700.0 - altitude / 9000.0, altitude / 15000.0 + time / 240.0), 1.5).r * 0.4;
				float sheet = weather.g * smoothstep(0.3, 0.62, curtain + 0.25 * weather.g - 0.05) * smoothstep(500.0, 2500.0, t) * (1.0 - smoothstep(0.35, 0.7, ray.y));
				float stay = exp(-sheet * stride / 1500.0);
				float part = through * (1.0 - stay);
				sum += part * vec3(0.02 * halo, 0.4, t);
				seen += part;
				through *= stay;
			}
		} else {
			d = storm_cloud(flat_at, altitude, weather, t);
		}
		if (d > 0.01) {
			float at = t;
			if (clear) {
				float outside = last;
				for (int k = 0; k < 8; k++) {
					float middle = 0.5 * (outside + at);
					vec2 p = ray.xz * middle * shrink;
					if (storm_cloud(p, eye + middle * ray.y + middle * middle * curve, weather_near(p, 0.0), middle) > 0.01) {
						at = middle;
					} else {
						outside = middle;
					}
				}
				flat_at = ray.xz * at * shrink;
				altitude = eye + at * ray.y + at * at * curve;
				weather = weather_near(flat_at, 0.0);
			}
			float above = storm_cloud(flat_at + sun.xz * 500.0, altitude + sun.y * 500.0, weather, at * 4.0) * 600.0
					+ storm_cloud(flat_at + sun.xz * 1600.0, altitude + sun.y * 1600.0, weather_near(flat_at + sun.xz * 1600.0, 0.0), at * 8.0) * 1500.0;
			float lit = exp(-above * 0.0016) * 0.85 + 0.15 * exp(-above * 0.0004);
			float q = clamp((altitude - CLOUD_BOTTOM) / (storm_top(weather, storm_kind(flat_at)) - CLOUD_BOTTOM), 0.0, 1.0);
			float dark = 1.0 - 0.35 * weather.a * (1.0 - q);   // heavy with rain
			float stay = exp(-d * min(stride, 2500.0) * 0.005);
			float part = through * (1.0 - stay);
			sum += part * vec3(lit * halo * dark, mix(0.5, 1.0, sqrt(q)) * dark, at);
			seen += part;
			through *= stay;
		}
		clear = d <= 0.01;
		last = t;
		if (through < 0.03) {
			break;
		}
	}
	return vec4(sum / max(seen, 0.001), seen);
}

// Thin clouds at HIGH metres: long streaks that show how the wind blows there.
vec4 streaks(vec3 ray, float t, float reach, float halo) {
	vec2 flat_at = ray.xz * t * PLANET_RADIUS / (PLANET_RADIUS + eye);
	vec2 wind = air_near(flat_at).ba;
	float speed = length(wind);
	float there = smoothstep(9.0, 19.0, speed) * (1.0 - smoothstep(0.5 * reach, reach, t));
	if (there <= 0.0) {
		return vec4(0.0);
	}
	vec2 along = wind / speed * broad_turns;
	vec2 at = broad_at + flat_at * broad_turns;
	float blur = log2(max(t * pixel_angle / max(abs(ray.y), 0.05) * broad_turns * 512.0 * 9.0, 1.0));
	float sum = 0.0;
	for (int k = -7; k <= 7; k++) {
		float share = 1.0 - float(k * k) / 64.0;   // they thin out toward their ends
		sum += textureLod(cover_map, (at + along * float(k) * 900.0) * 9.0, blur).r * share;
	}
	float where = textureLod(cover_map, at.yx + vec2(0.31, 0.83), 4.0).r;   // in some parts of the sky
	float cover = smoothstep(-0.02, 0.16, sum / 10.625 - 0.5 + 0.3 * (where - 0.5)) * there * 0.6;
	return vec4(0.75 * halo, 0.85, t, cover);
}

// Mixes in what the frame before saw in the same direction from the same place (at the same
// distance for a cloud), weighted by how much cloud there was.
vec4 with_before(vec4 now, vec3 ray) {
	float away = now.a > 0.01 ? now.b * 1000.0 : 1e9;   // m (b is in km)
	vec3 seen = transpose(last_view_to_local) * (ray * away - last_offset);
	if (seen.z > -1.0) {
		return now;
	}
	vec2 p = seen.xy / -seen.z / last_slope;
	vec2 uv = vec2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return now;
	}
	vec4 past = textureLod(history, uv, 0.0);
	float cover = mix(now.a, past.a, history_share);
	if (cover < 0.0005) {
		return vec4(now.rgb, cover);
	}
	vec3 mixed = mix(now.rgb * now.a, past.rgb * past.a, history_share) / cover;
	return vec4(mixed, cover);
}

void fragment() {
	vec2 at = UV + jitter * SCREEN_PIXEL_SIZE;
	vec3 ray = view_to_local * normalize(vec3((at.x * 2.0 - 1.0) * view_slope.x, (1.0 - at.y * 2.0) * view_slope.y, -1.0));
	vec2 low = crossings(ray.y, CLOUD_BOTTOM);
	vec2 high = crossings(ray.y, CLOUD_TOP);
	vec2 ground = crossings(ray.y, 0.0);
	bool hits_ground = ground.x < ground.y && ground.y > 0.0 && eye > 0.0;
	float from = 0.0;
	float to = -1.0;
	if (eye < CLOUD_BOTTOM) {
		if (!hits_ground) {
			from = low.y;
			to = high.y;
		}
	} else if (high.x < high.y && high.y > 0.0) {
		from = eye > CLOUD_TOP ? high.x : 0.0;
		to = low.x < low.y && low.y > 0.0 ? low.x : high.y;
	}
	float reach = 160000.0 + eye * 3.0;
	// Every pixel starts a little differently, so the steps don't show as layers.
	float start = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))) + frame_offset);
	float halo = 0.75 + 1.1 * pow(max(dot(ray, sun), 0.0), 10.0);
	vec4 result = vec4(0.0);
	if (to > from && from < reach) {
		result = low_layer(ray, from, to, start, reach, halo);
	}
	vec2 top = crossings(ray.y, STORM_TOP);
	if (top.x < top.y && top.y > 0.0) {
		float near = max(top.x, 0.0);
		float far = min(hits_ground ? ground.x : top.y, weather_extent * 0.5 + eye);
		if (far > near) {
			vec4 storm = storms(ray, near, far, start * 0.4, halo);
			result = storm.b < result.b || result.a <= 0.0 ? combine(storm, result) : combine(result, storm);
		}
	}
	if (!(eye < HIGH && hits_ground)) {
		vec2 high_at = crossings(ray.y, HIGH);
		float t = eye < HIGH ? high_at.y : high_at.x;
		if (high_at.x < high_at.y && t > 0.0) {
			vec4 thin = streaks(ray, t, reach, halo);
			result = eye < HIGH ? combine(result, thin) : combine(thin, result);
		}
	}
	vec4 now = vec4(result.rg, result.b * 0.001, result.a);
	// What was seen before is looked up from the middle of the pixel, not from where this frame's
	// ray went through it: else the whole picture would shift with every frame's jitter.
	vec3 middle = view_to_local * normalize(vec3((UV.x * 2.0 - 1.0) * view_slope.x, (1.0 - UV.y * 2.0) * view_slope.y, -1.0));
	COLOR = history_share > 0.0 ? with_before(now, middle) : now;
}
