shader_type spatial;
render_mode skip_vertex_transform;
// Structures very far away: a box with a roof for each. The instance's own axes hold half its sides and
// the height of its walls. INSTANCE_CUSTOM: x = row + 128 * slot of its walls + 2048 * slot of its roof, y = height
// of the roof above the walls, z and w as in structure.gdshaderinc. UV.x = 1 on the roof,
// UV.y = 1 on its ridge, UV2.x = the side of it, -1 or 1.

#include "res://assets/shaders/structure.gdshaderinc"

varying vec3 world_pos;
varying vec3 facing;
varying flat vec3 wall_color;
varying flat vec3 roof_color;
varying flat float chance;
varying flat float windows;
varying vec3 place;       // metres in its own frame
varying float shown;

void vertex() {
	vec2 flat_at = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y);
	vec4 far = reaches[int(INSTANCE_CUSTOM.z)];
	float away = structure_distance(flat_at);
	shown = smoothstep(far.y * 0.86, far.y, away) * (1.0 - smoothstep(far.z * 0.8, far.z, away)) * put_there(INSTANCE_CUSTOM.w);
	int code = int(INSTANCE_CUSTOM.x + 0.5);
	float row = float(code % 128);
	int wall = (code / 128) % 16;
	wall_color = palette_color(row, wall);
	roof_color = palette_color(row, code / 2048);
	windows = wall == PRIMARY ? 1.0 : 0.0;
	chance = fract(INSTANCE_CUSTOM.z);
	vec3 half_size = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	vec3 point = mat3(MODEL_MATRIX) * VERTEX;
	point.y += UV.y * INSTANCE_CUSTOM.y - (VERTEX.y < 0.5 ? 2.0 : 0.0);
	place = vec3(VERTEX.x * half_size.x, point.y, VERTEX.z * half_size.z);
	// The roof leans as steep as it is high.
	vec3 normal = UV.x > 0.5 ? normalize(vec3(0.0, half_size.z, UV2.x * INSTANCE_CUSTOM.y)) : NORMAL;
	facing = normalize(MODEL_MATRIX[0].xyz / half_size.x * normal.x + vec3(0.0, normal.y, 0.0) + MODEL_MATRIX[2].xyz / half_size.z * normal.z);
	world_pos = base + point;
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	VERTEX = shown <= 0.0 ? vec3(0.0, 0.0, 1e9) : (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
}

void fragment() {
	float pattern = screen_pattern(FRAGCOORD.xy);
	if (1.0 - pattern >= shown + 0.001) {
		discard;
	}
	bool roof = UV.x > 0.5;
	vec3 color = roof ? roof_color : wall_color;
	if (!roof && windows > 0.5) {
		// About as dark as its windows make it, and some of them lit at night.
		vec2 at = vec2(abs(facing.x) > abs(facing.z) ? place.z : place.x, place.y);
		vec2 cell = floor(at / vec2(3.0, 3.2));
		float plain = smoothstep(0.8, 2.4, max(fwidth(at.x), fwidth(at.y)));
		color *= 0.86;
		float lit = mix(step(0.62, fract(sin(dot(cell + chance * 91.0, vec2(12.9898, 78.233))) * 43758.5)), 0.38, plain);
		EMISSION = LIT_COLOR * 0.13 * lit * night_at(world_pos);
	}
	ALBEDO = color;
	ROUGHNESS = 0.9;
	SPECULAR = 0.15;
	AO = sky_share(facing, up_at(world_pos));
	FOG = world_haze_at(world_pos);
}
