shader_type canvas_item;
// Rivers, lakes, oases and volcanoes over the world map (scripts/ui/components/map_view.gd), one
// mesh for all of them (UnpWorldSurface.make_map_details). It stays as it is: turning, zooming and
// unrolling the map all happen here. What lies behind the globe isn't drawn, and small things
// only show once you zoom in.
//   CUSTOM0.xyz  where it is, a direction; CUSTOM0.w: rivers: which bank, 1 or -1; else 0
//   CUSTOM1.xyz  rivers: the next place along it; else the middle of the lake or volcano
//   CUSTOM1.w    how large it is among its kind, 0..1
//   UV.x         half its width, in radians

uniform bool flat_view = false;
uniform vec2 view_size = vec2(100.0);
uniform float scale = 100.0;
uniform vec2 centre = vec2(0.0);
uniform mat3 turn = mat3(1.0);
uniform float shown = 1.0;       // share of them that shows at this zoom

const float PI_ = 3.14159265;

varying vec3 where;
varying vec2 pixel;

// Pixels from the middle of the view; z: how far it faces you.
vec3 project(vec3 d) {
	if (flat_view) {
		float across = mod(atan(-d.z, d.x) - centre.x + PI_, 2.0 * PI_) - PI_;
		return vec3(vec2(across, centre.y - asin(clamp(d.y, -1.0, 1.0))) * scale, 1.0);
	}
	vec3 seen = d * turn;
	return vec3(vec2(seen.x, -seen.y) * scale, seen.z);
}

void vertex() {
	where = CUSTOM0.xyz;
	float importance = smoothstep(1.0 - shown - 0.06, 1.0 - shown + 0.02, CUSTOM1.w);
	COLOR.a *= importance;
	float half_width = UV.x * scale;
	vec3 at;
	if (CUSTOM0.w != 0.0) {
		at = project(where);
		vec2 way = project(CUSTOM1.xyz).xy - at.xy;
		vec2 across = length(way) > 1e-5 ? normalize(vec2(-way.y, way.x)) : vec2(0.0);
		at.xy += across * CUSTOM0.w * max(half_width, mix(0.55, 1.0, CUSTOM1.w));
	} else {
		// Never less than a dot.
		where = normalize(CUSTOM1.xyz + (where - CUSTOM1.xyz) * max(1.0, 1.6 / max(half_width, 1e-6)));
		at = project(where);
	}
	// On the globe a point behind it still projects to where it would be: the edge cuts the
	// triangle cleanly (fragment), instead of a vertex thrown away stretching it across the view.
	if (importance <= 0.0 || (flat_view && at.z < 0.02)) {
		at.xy = vec2(-1e5);
		COLOR.a = 0.0;
	}
	pixel = at.xy;
	VERTEX = at.xy + view_size * 0.5;
}

void fragment() {
	// Triangles torn apart by the edge of the map or of the globe.
	vec3 here = project(normalize(where));
	if (here.z < 0.0 || (flat_view && distance(here.xy, pixel) > 12.0 + scale * 0.02)) {
		discard;
	}
	float shade = flat_view ? 1.0 : mix(0.55, 1.06, smoothstep(0.0, 0.75, here.z));
	float edge = flat_view ? 1.0 : smoothstep(0.0, 0.04, here.z);   // fades over the horizon
	COLOR = vec4(COLOR.rgb * shade, COLOR.a * edge);
}
