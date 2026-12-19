shader_type canvas_item;
// The brush and the start marker over the world map (scripts/ui/components/map_view.gd), round on
// the sphere in both views. The uniforms are those of map_view.gdshader.

uniform bool flat_view = false;
uniform vec2 view_size = vec2(100.0);
uniform float scale = 100.0;
uniform vec2 centre = vec2(0.0);
uniform mat3 turn = mat3(1.0);
uniform vec4 brush = vec4(0.0, 1.0, 0.0, 0.0);    // direction, radius in radians (0 = none)
uniform vec4 marker = vec4(0.0, 1.0, 0.0, 0.0);   // direction, w = 1 if there is one
uniform vec4 marker_color : source_color = vec4(1.0, 0.78, 0.33, 1.0);

float angle_to(vec3 a, vec3 b) {
	return 2.0 * asin(clamp(length(a - b) * 0.5, 0.0, 1.0));
}

// Lays a colour over what is there already.
vec4 over(vec4 below, vec3 color, float cover) {
	float a = cover + below.a * (1.0 - cover);
	return a <= 0.0 ? vec4(0.0) : vec4((color * cover + below.rgb * below.a * (1.0 - cover)) / a, a);
}

void fragment() {
	vec2 at = (UV - 0.5) * view_size;
	vec3 direction;
	if (flat_view) {
		vec2 place = centre + vec2(at.x, -at.y) / scale;
		if (abs(place.y) > 1.5707964) {
			discard;
		}
		direction = vec3(cos(place.y) * cos(place.x), sin(place.y), -cos(place.y) * sin(place.x));
	} else {
		vec2 p = vec2(at.x, -at.y) / scale;
		if (dot(p, p) > 1.0) {
			discard;
		}
		direction = turn * vec3(p, sqrt(1.0 - dot(p, p)));
	}
	vec4 color = vec4(0.0);
	if (marker.w > 0.5) {
		float pixels = angle_to(direction, marker.xyz) * scale;
		color = over(color, vec3(0.0), 1.0 - smoothstep(9.0, 10.5, pixels));
		color = over(color, marker_color.rgb, 1.0 - smoothstep(6.5, 8.0, pixels));
	}
	if (brush.w > 0.0) {
		float edge = abs(angle_to(direction, brush.xyz) - brush.w) * scale;
		color = over(color, vec3(0.0), 0.7 * (1.0 - smoothstep(1.5, 3.0, edge)));
		color = over(color, vec3(1.0), 1.0 - smoothstep(0.6, 1.6, edge));
	}
	COLOR = color;
}
