shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
// Draws a tree's model for the pictures tree_far.gdshader shows: light, leaf or wood, facing up.

uniform bool leafy = false;

varying float up;

void vertex() {
	up = NORMAL.y;   // in the model, however it is turned for the picture
}

void fragment() {
	float light = 0.35 + 0.65 * COLOR.r;
	if (leafy) {
		light *= 0.72 + 0.4 * COLOR.b;
	}
	ALBEDO = vec3(clamp(light, 0.0, 1.0), leafy ? 1.0 : 0.0, up * 0.5 + 0.5);
}
