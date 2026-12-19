shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
// Draws a tree's model for the pictures tree_far.gdshader shows: light, leaf or wood, facing up; or
// (`directions`) which way its faces look: right, up, out of the picture.

uniform bool leafy = false;
uniform bool directions = false;

varying float up;
varying vec3 looks;

void vertex() {
	looks = normalize(mat3(MODEL_MATRIX) * NORMAL);
	up = NORMAL.y;   // in the model, however it is turned for the picture
}

void fragment() {
	float light = 0.35 + 0.65 * COLOR.r;
	if (leafy) {
		light *= 0.72 + 0.4 * COLOR.b;
	}
	if (directions) {
		vec3 way = normalize(looks);
		ALBEDO = (way.z < 0.0 ? -way : way) * 0.5 + 0.5;   // the inside of a crown looks our way too
	} else {
		ALBEDO = vec3(clamp(light, 0.0, 1.0), leafy ? 1.0 : 0.0, up * 0.5 + 0.5);
	}
}
