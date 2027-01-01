shader_type spatial;
// One raindrop landing (RainSplashes): a thin ring of water that runs outward over what it hit, a
// little crown thrown up in the middle, and a few droplets that fly out of it and fall back. All of
// it lies on or stands up from the surface, so it reads the same from above as from the side.
// The instance's +y is the way up from the surface, its length how big the splash is.
// INSTANCE_CUSTOM: when it landed on `clock`, a random number. Instance colour: how what it hit moves, m/s.
// UV2.x says what a corner belongs to: 0 the ring, 1 the crown, 2 and more: a droplet each.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 tint : source_color = vec4(0.8, 0.86, 0.92, 0.6);   // lit by the sky (WeatherEffects)
uniform float clock = 0.0;             // seconds, starts over after `turn`
uniform float turn = 4.0;
uniform float lasts = 0.3;             // seconds
uniform vec3 up = vec3(0.0, 1.0, 0.0); // against gravity, in the scene
uniform float seen_to = 16.0;          // metres

varying float part;
varying float age;
varying float fades;

float random(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

void vertex() {
	float seed = INSTANCE_CUSTOM.y;
	age = mod(clock - INSTANCE_CUSTOM.x + turn, turn) / lasts;
	part = UV2.x;
	vec3 centre = MODEL_MATRIX[3].xyz + COLOR.rgb * age * lasts;   // it stays on what it hit
	float size = length(MODEL_MATRIX[1].xyz);
	float away = distance(centre, CAMERA_POSITION_WORLD);
	float seems = away * 1.3 / PROJECTION_MATRIX[1][1];   // as far as it seems: nearer when zooming
	size *= mix(1.0, 2.4, smoothstep(12.0, 45.0, seems));  // further away each stands for several
	fades = (1.0 - smoothstep(seen_to * 0.7, seen_to, seems)) * smoothstep(0.15, 0.5, away);
	mat3 lie = mat3(normalize(MODEL_MATRIX[0].xyz), normalize(MODEL_MATRIX[1].xyz), normalize(MODEL_MATRIX[2].xyz));
	vec3 at = centre;
	if (part < 0.5) {
		at += lie * vec3(VERTEX.x, 0.0, VERTEX.z) * size * mix(0.02, 0.1, sqrt(clamp(age, 0.0, 1.0)));
		at += normalize(CAMERA_POSITION_WORLD - centre) * min(0.012 + seems * 0.004, away * 0.3);   // clear of the ground
	} else if (part < 1.5) {
		// Rises and opens, then sinks back.
		float t = clamp(age / 0.6, 0.0, 1.0);
		float high = 0.045 * sin(3.1416 * t) * size;
		float wide = mix(0.012, 0.035, t) * mix(1.0, 1.5, UV.y) * size;
		at += lie * vec3(VERTEX.x * wide, UV.y * high * (mod(floor(UV.x * 10.0 + 0.5), 2.0) < 0.5 ? 1.25 : 0.55), VERTEX.z * wide);
	} else {
		float n = part + seed * 17.0;
		float around = 6.2831853 * (random(n) * 0.6 + part * 0.29);
		float t = age * lasts;
		vec3 thrown = lie * vec3(cos(around), 0.0, sin(around)) * mix(0.25, 0.75, random(n + 3.1)) + lie[1] * mix(0.7, 1.5, random(n + 7.7));
		at += (thrown * t) * sqrt(size) - up * 4.9 * t * t;
		// Back on the ground: judged by its middle, so that all its corners go at once.
		if (dot(at - centre, lie[1]) < -0.004) {
			fades = 0.0;
		}
		// A dot that faces the camera, never smaller than about a pixel.
		float dot_size = max(mix(0.003, 0.0065, random(n + 1.3)) * size, 1.3 * away / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y));
		at += (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y * 1.4) * dot_size;
	}
	if (age >= 1.0 || fades <= 0.0) {
		at = centre;   // all corners in one place: nothing is drawn
	}
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
}

void fragment() {
	float shape;
	if (part < 0.5) {
		float r = length(UV * 2.0 - 1.0);
		float rim = smoothstep(0.7, 0.88, r) * (1.0 - smoothstep(0.9, 1.0, r));
		shape = (rim + 0.1 * (1.0 - smoothstep(0.5, 0.9, r))) * (1.0 - age) * 0.8;
	} else if (part < 1.5) {
		shape = mix(0.6, 0.15, UV.y) * (1.0 - smoothstep(0.35, 0.6, age));
	} else {
		shape = (1.0 - smoothstep(0.5, 1.0, length(UV * 2.0 - 1.0))) * (1.0 - smoothstep(0.7, 1.0, age));
	}
	ALBEDO = tint.rgb;
	ALPHA = tint.a * max(shape, 0.0) * fades;
}
