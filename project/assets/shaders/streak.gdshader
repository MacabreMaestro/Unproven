shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
// A raindrop, a grain of dust or a snowflake from drifting_particles.gdshader, drawn as a thin
// streak along the way it moves and turned to face the camera. It always lies in the world's
// directions, however the camera turns. Lit by the light of the sky (`tint`), so it is dark at night.

uniform vec4 tint : source_color = vec4(0.7, 0.76, 0.84, 0.28);
uniform float width = 0.012;        // metres
uniform float zoom = 1.0;           // how much the camera magnifies: drops shrink as much, so zooming
                                    // in on rain still shows a fine, even veil
uniform float near_fade = 0.5;      // metres: nothing thick right before the eyes
uniform float round_ = 0.0;         // 1: soft dots (snow, dust) instead of streaks

varying float alpha;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 along = MODEL_MATRIX[1].xyz / zoom;
	float size = length(MODEL_MATRIX[0].xyz);
	vec3 to_camera = CAMERA_POSITION_WORLD - centre;
	vec3 side = cross(along, to_camera);
	side = length(side) > 1e-6 ? normalize(side) : INV_VIEW_MATRIX[0].xyz;
	float w = width * size / zoom;
	vec3 at = centre + side * VERTEX.x * w + along * VERTEX.y * mix(1.0, w / max(length(along), 1e-4), round_);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
	float away = length(to_camera);
	alpha = COLOR.a * smoothstep(near_fade, near_fade * 4.0, away);
}

void fragment() {
	float across = abs(UV.x * 2.0 - 1.0);
	float shape = round_ > 0.5 ? 1.0 - smoothstep(0.4, 1.0, length(UV * 2.0 - 1.0)) : (1.0 - across) * smoothstep(0.0, 0.25, UV.y) * smoothstep(0.0, 0.25, 1.0 - UV.y);
	ALBEDO = tint.rgb;
	ALPHA = tint.a * alpha * shape;
}
