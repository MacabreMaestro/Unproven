// What the vehicle editor adds to the look of parts (vehicle_block.gdshader, vehicle.gdshader in
// the editor): thin lines on the borders of the cells, on flat and sloping faces alike, and the
// bodies one isn't building on faded and darker. The body of each corner is in UV2.x (0: the main
// one, see body_key() in C++), whether the grid may be drawn there in UV2.y (not on round things).

uniform float grid = 0.0;          // 1: lines on the borders of the cells
uniform float active_body = -1.0;  // the body being built on; -1: all alike
uniform float cell = 0.2;          // metres

// vertex() sets them: editing_at = VERTEX / cell; editing_normal = NORMAL; editing_body = UV2.x;
// editing_grid = UV2.y;
varying vec3 editing_at;           // in the vehicle's frame, cells
varying vec3 editing_normal;
varying float editing_body;
varying float editing_grid;

// How dark the lines of the grid are here (0..1).
float grid_lines() {
	if (grid < 0.5 || editing_grid < 0.5) {
		return 0.0;
	}
	vec3 n = abs(normalize(editing_normal));
	// Where the face crosses the border of a cell along each axis it doesn't look along: on a slope
	// that is two of them, on a flat face the other two.
	vec3 near = abs(fract(editing_at + 0.5) - 0.5) / max(fwidth(editing_at), vec3(1e-4));
	float line = 1.0;
	if (n.x < 0.98) line = min(line, near.x);
	if (n.y < 0.98) line = min(line, near.y);
	if (n.z < 0.98) line = min(line, near.z);
	return (1.0 - smoothstep(0.4, 1.3, line)) * 0.65;
}

// What becomes of a colour: darker on the grid, faded and darker on other bodies.
vec3 editing_color(vec3 color) {
	color = mix(color, vec3(0.0), grid_lines());
	if (active_body >= 0.0 && abs(editing_body - active_body) > 0.5) {
		float grey = dot(color, vec3(0.3, 0.59, 0.11));
		color = mix(color, vec3(grey), 0.65) * 0.38;
	}
	return color;
}
