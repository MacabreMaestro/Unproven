shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
// A raindrop, a grain of dust or a snowflake from drifting_particles.gdshader, drawn as a thin
// streak along the way it moves and turned to face the camera. It always lies in the world's
// directions, however the camera turns. Lit by the light of the sky (`tint`), so it is dark at night.
//
// Zoom: a camera that magnifies Z times sees a cone Z times narrower. Drawing every particle Z times
// further along the view than it is fills that cone exactly as the normal view is filled: as many
// particles, as big and as quick to the eye, on Z times as much weather. So zooming in on rain or
// snow looks like rain or snow far away, not a few huge or racing drops. Dust and snow drawn
// further away are kept as high above the ground there as they are where they are. That is done
// from `zoom_eye` along `zoom_forward` when they are given (WeatherEffects: they stay as they were
// while the world stands still, so turning the camera then doesn't sweep the particles around),
// else from the camera.

#include "res://assets/shaders/particle_ground.gdshaderinc"

uniform vec4 tint : source_color = vec4(0.7, 0.76, 0.84, 0.28);
uniform float width = 0.012;        // metres
uniform float zoom = 1.0;           // how much the camera magnifies
uniform vec3 zoom_eye = vec3(0.0);
uniform vec3 zoom_forward = vec3(0.0);   // none: the camera's
uniform float near_fade = 0.5;      // metres: nothing thick right before the eyes
uniform float round_ = 0.0;         // 1: soft dots (snow, dust) instead of streaks
uniform float hugs_ground = 0.0;    // 1: dust and snow (see above)
uniform vec3 box_centre = vec3(0.0);    // the particles' box (drifting_particles.gdshader)
uniform mat3 box_basis = mat3(1.0);

varying float alpha;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	float behind = 0.0;
	if (zoom > 1.001) {
		bool given = dot(zoom_forward, zoom_forward) > 0.5;
		vec3 forward = given ? zoom_forward : -INV_VIEW_MATRIX[2].xyz;
		float ahead = dot(centre - (given ? zoom_eye : CAMERA_POSITION_WORLD), forward);
		behind = step(ahead, 0.0);
		vec3 drawn = centre + forward * max(ahead, 0.0) * (zoom - 1.0);
		if (hugs_ground > 0.5) {
			vec2 was = ((centre - box_centre) * box_basis).xz;
			vec2 now = ((drawn - box_centre) * box_basis).xz;
			drawn += box_basis[1] * (ground_below(now) - ground_below(was));
		}
		centre = drawn;
	}
	vec3 along = MODEL_MATRIX[1].xyz;
	float size = length(MODEL_MATRIX[0].xyz);
	vec3 to_camera = CAMERA_POSITION_WORLD - centre;
	// Never thinner than a pixel, but fainter: thinner ones would only flicker.
	float drawn = width * size;
	float w = max(drawn, 1.6 * length(to_camera) / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y));
	vec3 side = cross(along, to_camera);
	side = length(side) > 1e-6 ? normalize(side) : INV_VIEW_MATRIX[0].xyz;
	vec3 at = centre + side * VERTEX.x * w + along * VERTEX.y * mix(1.0, w / max(length(along), 1e-4), round_);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
	float away = length(to_camera);
	alpha = COLOR.a * smoothstep(near_fade * zoom, near_fade * zoom * 4.0, away) * (1.0 - behind) * drawn / w;
}

void fragment() {
	float across = abs(UV.x * 2.0 - 1.0);
	float shape = round_ > 0.5 ? 1.0 - smoothstep(0.4, 1.0, length(UV * 2.0 - 1.0)) : (1.0 - across) * smoothstep(0.0, 0.25, UV.y) * smoothstep(0.0, 0.25, 1.0 - UV.y);
	ALBEDO = tint.rgb;
	ALPHA = tint.a * alpha * max(shape, 0.0);   // smoothing the edges samples a little outside of it
}
