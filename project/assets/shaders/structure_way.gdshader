shader_type spatial;
render_mode skip_vertex_transform, shadows_disabled;
// Streets, roads and runways (core/structures/structure_cell.h: WayMesh). Up close they lie exactly on the
// ground's triangles; beyond UnpStructureView.kWaysNear plain bands take over (`plain_bands`).
// VERTEX: from the corner of the square, y = altitude. UV: metres across from the middle and along.
// COLOR: what it is, half its width in 1/8 m, which lies on top, its own number.

#include "res://assets/shaders/structure.gdshaderinc"

uniform bool plain_bands = false;
uniform float reach = 5200.0;
uniform vec3 dirt_color : source_color = vec3(0.47, 0.37, 0.25);
uniform vec3 dirt_dark_color : source_color = vec3(0.34, 0.26, 0.17);
uniform vec3 desert_dirt_color : source_color = vec3(0.66, 0.5, 0.33);
uniform vec3 asphalt_color : source_color = vec3(0.25, 0.25, 0.255);
uniform vec3 concrete_color : source_color = vec3(0.55, 0.54, 0.5);
uniform vec3 walk_color : source_color = vec3(0.5, 0.48, 0.45);
uniform vec3 line_color : source_color = vec3(0.78, 0.76, 0.68);
const float NEAR = 900.0;
const int DIRT = 0;
const int PAVED = 1;
const int MAIN = 2;
const int CONCRETE_WAY = 3;
const int WALK = 4;

varying vec3 world_pos;
varying vec2 flat_at;
varying flat int kind;
varying flat float half_wide;
varying flat float patched;     // where ways meet
varying flat float desert;
varying flat float chance;

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;
	flat_at = corner.xz + VERTEX.xz;
	world_pos = bend(flat_at, VERTEX.y);
	int code = int(COLOR.r * 255.0 + 0.5);
	kind = code % 16;
	patched = float((code / 16) % 2);
	desert = float((code / 32) % 2);
	half_wide = COLOR.g * 255.0 / 8.0;
	chance = COLOR.a;
	float order = COLOR.b * 255.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(up_at(world_pos), 0.0)).xyz);
	vec3 view = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	// A little toward the eye, along the line of sight: on the ground and on each other without flicker,
	// and not moved on the screen. The plain bands more: the ground under them is coarser.
	float away = length(view);
	float nearer = 0.012 + 0.006 * order + away * ((plain_bands ? 0.012 : 0.0016) + 0.00045 * order);
	VERTEX = view * (1.0 - min(nearer / max(away, 0.1), 0.3));
}

void fragment() {
	float away = length(VERTEX);
	float pattern = screen_pattern(FRAGCOORD.xy);
	float near = 1.0 - smoothstep(NEAR * 0.8, NEAR * 0.95, away);
	float shown = plain_bands ? (1.0 - near) * (1.0 - smoothstep(reach * 0.8, reach, away)) : near;
	if (plain_bands ? 1.0 - pattern >= shown + 0.001 : pattern >= shown) {
		discard;
	}
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = dot(facet, VIEW) < 0.0 ? -facet : facet;
	vec3 world_facet = (INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz;
	float pixel = max(fwidth(UV.x), 1e-4);
	float pixel_along = max(fwidth(UV.y), 1e-4);
	float across = patched > 0.5 ? length(UV) : abs(UV.x);
	vec2 along_x = dFdx(flat_at);
	vec2 along_y = dFdy(flat_at);
	float broad = textureGrad(noise, flat_at / 32.0, along_x / 32.0, along_y / 32.0).r - 0.5;
	float fine = away < 60.0 ? textureGrad(noise, flat_at / 2.0, along_x / 2.0, along_y / 2.0).r - 0.5 : 0.0;
	float close_by = 1.0 - smoothstep(18.0, 60.0, away);
	vec3 color;
	float roughness = 0.93;
	if (kind == DIRT) {
		float edge = half_wide - across;
		float ragged = 0.55 + 0.9 * broad + 0.5 * fine;
		// Its edge frays into the grass, and in places grass grows between the ruts.
		float here = smoothstep(ragged - 0.45 - pixel, ragged + 0.25 + pixel, edge);
		if (patched < 0.5 && half_wide < 2.6) {
			float green = (1.0 - smoothstep(0.22, 0.5, across)) * smoothstep(-0.06, 0.08, broad + 0.4 * fine);
			here *= 1.0 - 0.85 * green * (1.0 - smoothstep(0.5, 1.6, pixel));
		}
		if (fract(pattern * 7.0 + 0.5 * pattern) >= here) {
			discard;
		}
		float rut = 1.0 - smoothstep(0.1, 0.42, abs(across - 0.78));
		color = mix(mix(dirt_color, desert_dirt_color, desert), dirt_dark_color * (1.0 + 0.7 * desert), clamp(0.35 * rut * (1.0 - patched) + 0.7 * broad + 0.25, 0.0, 1.0));
		if (close_by > 0.0) {
			// Grit and small stones, each its own shade.
			vec2 grit = flat_at / 0.085;
			vec2 stone = floor(grit);
			float own = fract(sin(dot(mod(stone, 512.0), vec2(12.9898, 78.233))) * 43758.5);
			float dot_size = 0.18 + 0.24 * fract(own * 17.0);
			float spot = step(0.93, own) * (1.0 - smoothstep(dot_size - 0.08, dot_size + 0.08, length(grit - stone - 0.5)));
			float fade = close_by * (1.0 - smoothstep(0.02, 0.06, pixel));
			color = mix(color, mix(vec3(0.13, 0.1, 0.07), vec3(0.34, 0.28, 0.21), fract(own * 31.0)), spot * fade * 0.7);
			color *= 1.0 + 0.35 * fine * close_by;
		}
		roughness = 0.97;
	} else if (kind == WALK) {
		color = walk_color * (1.0 + 0.2 * broad);
		float from_curb = across - (half_wide - 0.0);
		vec2 slab = vec2(UV.x, UV.y) / 1.2;
		vec2 off = abs(fract(slab) - 0.5) * 1.2;
		float joint = max(line_at(off.x - 0.6, 0.012, pixel), line_at(off.y - 0.6, 0.012, pixel_along));
		float own = fract(sin(dot(floor(slab), vec2(12.9898, 78.233))) * 43758.5);
		color *= 1.0 + close_by * (0.14 * (own - 0.5) + 0.2 * fine);
		color *= 1.0 - 0.45 * joint * close_by;
	} else if (kind == CONCRETE_WAY) {
		color = concrete_color * (1.0 + 0.25 * broad + 0.15 * fine);
		vec2 off = abs(fract(vec2(UV.x, UV.y) / 6.0) - 0.5) * 6.0;
		float joint = max(line_at(off.x - 3.0, 0.03, pixel), line_at(off.y - 3.0, 0.03, pixel_along));
		color *= 1.0 - 0.4 * joint;
		if (half_wide > 12.0) {   // a runway: marks where planes touch down and along its middle
			float dash = step(0.5, fract(UV.y / 24.0)) * line_at(UV.x, 0.35, pixel);
			color = mix(color, line_color, dash * 0.75);
			color *= 1.0 - 0.18 * (1.0 - smoothstep(2.0, 6.0, across)) * smoothstep(-0.1, 0.2, broad);   // rubber
		}
	} else {
		color = asphalt_color * (1.0 + 0.3 * broad + 0.35 * fine * close_by);
		if (close_by > 0.0) {   // chips of stone in it, a crack here and there
			float chips = textureGrad(noise, flat_at * 3.0, along_x * 3.0, along_y * 3.0).r;
			color *= 1.0 + 0.5 * close_by * (chips - 0.5);
			float n = textureGrad(noise, flat_at / 9.0 + chance, along_x / 9.0, along_y / 9.0).r - 0.5;
			float crack = (1.0 - smoothstep(0.0, 1.3, abs(n) / max(fwidth(n), 0.003))) * smoothstep(0.09, 0.2, broad);
			color *= 1.0 - 0.4 * crack * close_by;
		}
		if (patched < 0.5) {
			color *= 1.0 - 0.28 * smoothstep(half_wide - 0.7, half_wide - 0.1, across);   // dirt in the gutter
			if (kind == MAIN && !plain_bands) {
				float dash = smoothstep(0.0, pixel_along, fract(UV.y / 9.0) * 9.0) * (1.0 - smoothstep(3.0, 3.0 + pixel_along, fract(UV.y / 9.0) * 9.0));
				color = mix(color, line_color, line_at(UV.x, 0.06, pixel) * dash * 0.85);
			}
		}
		roughness = 0.85;
	}
	ALBEDO = color * (1.0 - 0.35 * wetness);
	ROUGHNESS = mix(roughness, kind == DIRT ? 0.6 : 0.28, wetness);
	SPECULAR = 0.2;
	NORMAL = facet;
	AO = sky_share(world_facet, up_at(world_pos));
	FOG = world_haze_at(world_pos);
}
