shader_type spatial;
// Water thrown up (WaterSplashes): a crown that rises, opens and falls back, drops that fly out of it,
// and soft spray over large ones. The same for a foot, a block or a ship: only its size differs.
// The instance's +y is up, its length the size of the splash in metres.
// INSTANCE_CUSTOM: when it began on `clock`, a random number, how long it lasts (s), how much of a
// crown it has (1 something fell in, 0 only spray). Instance colour: how the water is thrown, m/s.
// UV2.x says what a corner belongs to: 1 the crown, 2..27 a drop each, 28 and more: a puff of spray.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 tint : source_color = vec4(0.85, 0.9, 0.94, 0.85);   // lit by the sky (WaterMotion)
uniform float clock = 0.0;             // seconds, starts over after `turn`
uniform float turn = 60.0;
uniform vec3 up = vec3(0.0, 1.0, 0.0); // against gravity, in the scene

varying float part;
varying float age;
varying float fades;
varying float torn;   // a random number for the crown's strands
varying float above;                  // the water: spray thins out down to it

float random(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

void vertex() {
	float seed = INSTANCE_CUSTOM.y;
	above = 1.0;
	float lasts = max(INSTANCE_CUSTOM.z, 0.01);
	float t = mod(clock - INSTANCE_CUSTOM.x + turn, turn);
	age = t / lasts;
	part = UV2.x;
	torn = floor(seed * 97.0);
	vec3 centre = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[1].xyz);
	float away = distance(centre, CAMERA_POSITION_WORLD);
	// Gone where it is too small to be seen, later in a zoomed view.
	fades = smoothstep(0.1, 0.4, away) * (1.0 - smoothstep(90.0, 160.0, away / (size + 0.15) * 1.4 / PROJECTION_MATRIX[1][1]));
	mat3 lie = mat3(MODEL_MATRIX) / max(size, 1e-4);
	vec3 thrown = COLOR.rgb;
	vec3 at = centre;
	if (part < 1.5) {
		// Rises and opens, then sinks back; every other corner of its rim higher.
		float s = clamp(age / 0.7, 0.0, 1.0);
		float high = 0.75 * sin(3.1416 * sqrt(s)) * size * INSTANCE_CUSTOM.w;
		float wide = mix(0.45, 0.85, s) * mix(1.0, 1.45, UV.y) * size;
		float corner = floor(UV.x * 18.0 + 0.5);
		at += lie * vec3(VERTEX.x * wide, UV.y * high * mix(0.25, 1.25, random(mod(corner, 18.0) + seed * 31.0)), VERTEX.z * wide) + thrown * t * 0.25;
		if (INSTANCE_CUSTOM.w < 0.05) {
			fades = 0.0;
		}
	} else {
		bool puff = part > 27.5;
		float n = part + seed * 17.0;
		float around = 6.2831853 * random(n);
		// As high as it is large, whatever that is.
		float speed = sqrt(2.0 * 9.81 * size);
		vec3 out_ = lie * vec3(cos(around), 0.0, sin(around)) * (0.15 + 0.5 * random(n + 3.1)) + up * mix(0.45, 1.05, random(n + 7.7));
		vec3 velocity = out_ * speed * mix(0.75, 1.0, INSTANCE_CUSTOM.w) + thrown * mix(0.6, 1.1, random(n + 5.3));
		float drag = puff ? 1.6 : 0.35;
		float gone = (1.0 - exp(-drag * t)) / drag;
		at += lie * vec3(cos(around), 0.0, sin(around)) * size * 0.4 * random(n + 2.2);
		at += velocity * gone * (puff ? 0.7 : 1.0) - up * 4.905 * t * t * (puff ? 0.25 : 1.0);
		if (dot(at - centre, up) < -0.03 * size - 0.02) {   // back in the water
			fades = 0.0;
		}
		float dot_size;
		if (puff) {
			dot_size = size * mix(0.22, 0.6, clamp(age, 0.0, 1.0)) * mix(0.7, 1.2, random(n + 9.1));
			fades *= smoothstep(0.35, 1.2, size);   // only large ones raise any
		} else {
			dot_size = max(mix(0.012, 0.034, random(n + 1.3)) * pow(size, 0.65), away * 0.0008 / PROJECTION_MATRIX[1][1] * 1.4);
		}
		at += (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y * (puff ? 1.0 : 1.35)) * dot_size;
		above = puff ? dot(at - centre, up) / (0.35 * size) : 1.0;
	}
	if (age >= 1.0 || fades <= 0.0) {
		at = centre;   // all corners in one place: nothing is drawn
	}
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
}

void fragment() {
	float shape;
	if (part < 1.5) {
		// A thin sheet in strands, torn toward its rim.
		float across = UV.x * 41.0;
		float strand = mix(random(floor(across) + torn), random(mod(floor(across) + 1.0, 41.0) + torn), smoothstep(0.0, 1.0, fract(across)));
		shape = mix(0.42, 0.75 * strand * strand, smoothstep(0.1, 0.9, UV.y)) * (1.0 - UV.y * 0.55) * (1.0 - smoothstep(0.35, 0.68, age));
	} else {
		float r = length(UV * 2.0 - 1.0);
		if (part < 27.5) {
			shape = (1.0 - smoothstep(0.55, 1.0, r)) * (1.0 - smoothstep(0.75, 1.0, age));
		} else {
			shape = pow(max(1.0 - r, 0.0), 1.3) * 0.42 * (1.0 - smoothstep(0.3, 1.0, age)) * smoothstep(0.0, 1.0, above);
		}
	}
	ALBEDO = tint.rgb;
	ALPHA = tint.a * max(shape, 0.0) * fades;
}
