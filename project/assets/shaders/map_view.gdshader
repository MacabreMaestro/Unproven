shader_type canvas_item;
// The world map, as a globe or unrolled (scripts/ui/components/map_view.gd). The brush and the
// start marker are drawn here too, so they are round on the sphere in both views.
// Directions: +y north pole, +x longitude 0, +z 90 degrees west (src/core/worldgen/net.h).

uniform sampler2D map : filter_linear_mipmap, repeat_enable;
uniform bool flat_view = false;
uniform vec2 view_size = vec2(100.0);     // pixels
uniform float scale = 100.0;              // pixels per radian in the middle
uniform vec2 centre = vec2(0.0);          // longitude, latitude in radians
uniform mat3 turn = mat3(1.0);            // from the globe as seen (x right, y up, z toward you)
uniform vec4 brush = vec4(0.0, 1.0, 0.0, 0.0);    // direction, radius in radians (0 = none)
uniform vec4 marker = vec4(0.0, 1.0, 0.0, 0.0);   // direction, w = 1 if there is one
uniform bool axis = false;                // shows the line the globe turns around
uniform vec4 marker_color : source_color = vec4(1.0, 0.78, 0.33, 1.0);
uniform vec4 space_color : source_color = vec4(0.03, 0.05, 0.08, 1.0);

const float AXIS = 1.09;   // radii the axis reaches from the middle
const float PI_ = 3.14159265;

float angle_to(vec3 a, vec3 b) {
	return 2.0 * asin(clamp(length(a - b) * 0.5, 0.0, 1.0));
}

void fragment() {
	vec2 at = (UV - 0.5) * view_size;   // pixels from the middle
	vec3 direction;
	float shade = 1.0;
	float cover = 1.0;
	float halo = 0.0;
	float foreshortened = 1.0;
	if (flat_view) {
		vec2 place = centre + vec2(at.x, -at.y) / scale;   // longitude, latitude
		cover = step(abs(place.y), PI_ * 0.5);
		direction = vec3(cos(place.y) * cos(place.x), sin(place.y), -cos(place.y) * sin(place.x));
	} else {
		vec2 p = vec2(at.x, -at.y) / scale;
		float r = length(p);
		cover = clamp((1.0 - r) * scale + 0.5, 0.0, 1.0);
		halo = exp(-max(r - 1.0, 0.0) * 22.0) * 0.5;
		float z = sqrt(max(1.0 - r * r, 0.0));
		foreshortened = max(z, 0.08);
		direction = turn * vec3(p, z);
		shade = mix(0.55, 1.06, smoothstep(0.0, 0.75, z));
	}
	vec2 uv = vec2(atan(-direction.z, direction.x) / (2.0 * PI_) + 0.5, 0.5 - asin(clamp(direction.y, -1.0, 1.0)) / PI_);
	// The level is worked out by hand: across the date line uv jumps.
	float texels = float(textureSize(map, 0).x) / (2.0 * PI_) / scale / foreshortened;
	vec3 color = textureLod(map, uv, max(0.0, log2(texels))).rgb * shade;
	if (marker.w > 0.5) {
		float pixels = angle_to(direction, marker.xyz) * scale;
		color = mix(color, vec3(0.0), 1.0 - smoothstep(9.0, 10.5, pixels));
		color = mix(color, marker_color.rgb, 1.0 - smoothstep(6.5, 8.0, pixels));
	}
	if (brush.w > 0.0) {
		float edge = abs(angle_to(direction, brush.xyz) - brush.w) * scale;
		color = mix(color, vec3(0.0), 0.7 * (1.0 - smoothstep(1.5, 3.0, edge)));
		color = mix(color, vec3(1.0), 1.0 - smoothstep(0.6, 1.6, edge));
	}
	vec3 outside = space_color.rgb + vec3(0.25, 0.5, 0.85) * halo;
	color = mix(outside, color, cover);
	if (axis && !flat_view) {
		vec3 pole = vec3(0.0, 1.0, 0.0) * turn;   // as seen: x right, y up, z toward you
		vec2 p = vec2(at.x, -at.y) / scale;
		float t = clamp(dot(p, pole.xy) / max(dot(pole.xy, pole.xy), 1e-4), -AXIS, AXIS);
		float line = 1.0 - smoothstep(1.0, 2.0, length(p - pole.xy * t) * scale);
		// Only the ends that stick out, and not behind the globe.
		float seen = step(1.0, abs(t)) * (t * pole.z > 0.0 ? 1.0 : 1.0 - cover);
		color = mix(color, vec3(0.95), line * seen);
	}
	COLOR = vec4(color, 1.0);
}
