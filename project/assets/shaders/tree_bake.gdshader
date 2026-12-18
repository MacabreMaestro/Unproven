shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
// Draws a tree's model for the pictures tree_far.gdshader shows: light, leaf or wood, facing up.

uniform bool leafy = false;
uniform sampler2D leaf_pictures : filter_linear_mipmap, repeat_disable;

varying float up;

void vertex() {
	up = NORMAL.y;   // in the model, however it is turned for the picture
}

void fragment() {
	float light = 0.35 + 0.65 * COLOR.r;
	if (leafy) {
		vec4 leaf = texture(leaf_pictures, UV);
		if (leaf.a < 0.4) {
			discard;
		}
		light *= 0.45 + 0.75 * leaf.r;
	}
	ALBEDO = vec3(clamp(light, 0.0, 1.0), leafy ? 1.0 : 0.0, up * 0.5 + 0.5);
}
