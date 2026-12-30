shader_type spatial;
// The light of a lamp in the air around it (ControlLook): a beam before a headlight, a halo round a
// bulb. Only fog and heavy rain show it, as much as there is of them at the camera (world_murk); in
// clear air nothing is drawn. Drawn as a box round what the lamp lights; along each view ray the
// light in the air is added up between where the ray enters the light's cone and where it leaves it
// or meets something. Drawn after the fog on the screen, so it takes away itself what the fog between
// it and the camera hides. Not on low quality.
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;

global uniform float world_murk;         // 0..1 (CloudLayer)
global uniform float world_quality;
instance uniform vec3 flare_color = vec3(0.0);
uniform float reach = 10.0;              // metres
uniform float spread_cos = -2.0;         // cosine of half the cone's angle; under -1: it shines all round
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

const float SHOWS = 0.05;                // how bright the air is next to what the lamp lights
const int STEPS = 10;

varying flat vec3 lamp;
varying flat vec3 axis;                  // the way it shines: its +y
varying vec3 at;

void vertex() {
	if (world_murk < 0.02 || world_quality < 0.5) {
		VERTEX = vec3(0.0);
	}
	lamp = MODEL_MATRIX[3].xyz;
	axis = normalize(MODEL_MATRIX[1].xyz);
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 eye = CAMERA_POSITION_WORLD - lamp;
	vec3 ray = normalize(at - CAMERA_POSITION_WORLD);
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_texture, SCREEN_UV).r, 1.0);
	float behind = abs(scene.w) > 1e-12 ? length(scene.xyz / scene.w) : 1e12;
	// The ball the lamp reaches.
	float along = dot(eye, ray);
	float nearest = max(dot(eye, eye) - along * along, 0.0);   // squared, of the ray to the lamp
	if (nearest >= reach * reach) {
		discard;
	}
	float half_way = sqrt(reach * reach - nearest);
	float from = max(-along - half_way, 0.0);
	float to = min(-along + half_way, behind);
	// And in it the cone.
	if (spread_cos > -1.0) {
		float square = spread_cos * spread_cos;
		float ray_up = dot(ray, axis);
		float eye_up = dot(eye, axis);
		float a = ray_up * ray_up - square;
		float b = ray_up * eye_up - square * along;
		float c = eye_up * eye_up - square * dot(eye, eye);
		float root = b * b - a * c;
		if (root <= 0.0 || abs(a) < 1e-6) {
			if (a < 0.0 || eye_up < 0.0 || c < 0.0) {
				discard;
			}
		} else {
			root = sqrt(root);
			float first = min((-b - root) / a, (-b + root) / a);
			float second = max((-b - root) / a, (-b + root) / a);
			if (a < 0.0) {
				from = max(from, first);
				to = min(to, second);
			} else if (ray_up > 0.0) {
				from = max(from, second);
			} else {
				to = min(to, first);
			}
		}
	}
	if (to <= from) {
		discard;
	}
	// Even steps in the angle seen from the lamp: most of them where it is brightest.
	float apart = max(sqrt(nearest), 0.12);
	float start = atan((from + along) / apart);
	float turn = atan((to + along) / apart) - start;
	float grain = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	float sum = 0.0;
	for (int i = 0; i < STEPS; i++) {
		float t = apart * tan(start + turn * (float(i) + grain) / float(STEPS));
		vec3 place = eye + ray * (t - along);
		float far = length(place);
		float lit = clamp(1.0 - far / reach, 0.0, 1.0);
		if (spread_cos > -1.0) {
			lit *= smoothstep(spread_cos, mix(spread_cos, 1.0, 0.6), dot(place, axis) / max(far, 0.001));
		}
		sum += lit * lit;
	}
	ALBEDO = flare_color * (sum / float(STEPS) * turn / apart * SHOWS * world_murk) * exp(-0.025 * world_murk * world_murk * max(max(-along, 0.0) - reach * 0.3, 0.0));
}
