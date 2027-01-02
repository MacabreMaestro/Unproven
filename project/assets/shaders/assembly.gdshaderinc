// How things are put together and how they fall apart, for anything made of parts: buildings and war
// works now, vehicles and whatever else comes later. Every corner knows the middle of its part and
// when that part's turn comes, 0..1 (Kit::finish for structures). That is all it needs, so it costs a few
// lines in the vertex shader while it lasts and nothing before or after.
//
// Going up: parts swing up from the ground beside where they belong, as if raised by ropes, and settle
// into place; large ones first, from the ground up. Coming down: the top gives way first, parts tumble and come to rest.

// A turn by `angle` round an axis of length 1.
vec3 assembly_turn(vec3 v, vec3 axis, float angle) {
	float c = cos(angle);
	return v * c + cross(axis, v) * sin(angle) + axis * dot(axis, v) * (1.0 - c);
}

// `progress`: 0..1 of the whole. `point`, `normal`: in the thing's own frame, metres, floor at 0.
// `part`: middle of the part, its turn. Returns how much of the part is there, 0..1.
float assembly_rise(inout vec3 point, inout vec3 normal, vec4 part, float progress) {
	float q = clamp((progress - part.w * 0.74) / 0.26, 0.0, 1.0);
	float settled = 1.0 - pow(1.0 - q, 3.0);
	float left = 1.0 - settled;
	vec3 out_way = vec3(part.x, 0.0, part.z);
	out_way = length(out_way) > 0.05 ? normalize(out_way) : vec3(0.0, 0.0, 1.0);
	vec3 axis = vec3(out_way.z, 0.0, -out_way.x);
	// Overshoots a touch before it sits.
	float lean = left * 1.35 - 0.07 * sin(q * 6.2831853) * (1.0 - q);
	point = part.xyz + assembly_turn(point - part.xyz, axis, lean);
	normal = assembly_turn(normal, axis, lean);
	point += out_way * left * 2.2;
	point.y -= left * min(max(part.y, 0.0) * 0.55, 5.0);
	return smoothstep(0.0, 0.22, q);
}

// `seconds` since it was hit. `tall`: its height.
float assembly_fall(inout vec3 point, inout vec3 normal, vec4 part, float seconds, float whole_time, float chance) {
	float own = fract(sin(dot(part.xyz, vec3(12.9898, 78.233, 37.719)) + chance * 7.0) * 43758.5453);
	float t = max(seconds - (1.0 - part.w) * 0.25 * whole_time - own * 0.1, 0.0);
	vec3 way = normalize(vec3(part.x + own - 0.5, 0.001, part.z + fract(own * 7.3) - 0.5));
	float drop = min(4.9 * t * t, max(part.y - 0.25, 0.0));
	float landed = max(part.y - 0.25, 0.0) > 0.01 ? drop / max(part.y - 0.25, 0.01) : min(t, 1.0);
	float angle = (1.0 + 1.5 * own) * min(t * 1.4, 1.6) * min(landed * 1.5, 1.0);
	vec3 axis = vec3(way.z, 0.0, -way.x);
	point = part.xyz + assembly_turn(point - part.xyz, axis, angle);
	normal = assembly_turn(normal, axis, angle);
	point += way * (0.6 + 1.6 * own) * min(t, 1.2);
	point.y -= drop;
	return 1.0 - smoothstep(0.72, 1.0, seconds / whole_time);
}
