shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
// A lightning bolt (Lightning): line pieces that turn to face the camera and stay at least a pixel
// or two wide however far away they are. Each corner knows how far down the bolt it is (UV.y), so
// the bolt can grow from the cloud to the ground before it flashes.
// Vertex data: VERTEX a point of the line, NORMAL the way to the next one, UV.x which side,
// UV.y how far down 0..1, UV2.x width in metres, UV2.y brightness 0..1.

uniform float reached = 1.0;      // how far down the bolt has grown, 0..1
uniform float strength = 1.0;     // brightness now
uniform vec3 color : source_color = vec3(1.0);

varying float bright;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 along = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	vec3 to_camera = CAMERA_POSITION_WORLD - at;
	vec3 side = cross(along, to_camera);
	side = length(side) > 1e-6 ? normalize(side) : INV_VIEW_MATRIX[0].xyz;
	float width = max(UV2.x, length(to_camera) * 0.0012);
	at += side * UV.x * width * 0.5;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at, 1.0);
	bright = UV2.y * step(UV.y, reached);
}

void fragment() {
	float across = abs(UV.x);
	float core = 1.0 - smoothstep(0.2, 1.0, across);
	ALBEDO = color * bright * strength * (0.4 + 6.0 * core);
	ALPHA = 1.0;
}
