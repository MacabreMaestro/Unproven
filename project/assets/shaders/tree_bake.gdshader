shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
// Draws a tree's model for the pictures tree_far.gdshader shows: light, leaf or wood, facing up; or
// (`directions`) which way its faces look: right, up, out of the picture.

uniform bool leafy = false;
uniform bool directions = false;

const float TILE = 1.2;   // Forests.TILE; there is an even number of rows and columns, so tiles meet at the middle

varying float up;
varying vec3 looks;
varying vec2 in_tile;   // 0..1 across this model's own part of the picture

void vertex() {
	looks = normalize(mat3(MODEL_MATRIX) * NORMAL);
	vec2 tile = floor(NODE_POSITION_WORLD.xy / TILE);
	in_tile = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xy / TILE - tile;
	up = NORMAL.y;   // in the model, however it is turned for the picture
}

void fragment() {
	// What is wider than its tile (the roots of a stump) must not show up in another tree's picture.
	if (any(lessThan(in_tile, vec2(0.004))) || any(greaterThan(in_tile, vec2(0.996)))) {
		discard;
	}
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
