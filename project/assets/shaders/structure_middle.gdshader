shader_type spatial;
render_mode skip_vertex_transform;
// Structures further away: their large shapes, with the windows painted on. They throw the shadow for the
// detailed models too, close by, where they aren't seen themselves.
// UV: metres along a wall and up it; UV2: height of a storey and width of a bay, 0: no windows (Kit::far_box).

#include "res://assets/shaders/structure.gdshaderinc"

uniform vec4 times = vec4(3.0, 0.35, 1.1, 0.06);

varying vec3 world_pos;
varying vec3 facing;
varying flat vec4 traits;      // row, chance, kind, is the sky's light on it
varying flat int slot;
varying float shown;
varying float up_there;

void vertex() {
	vec2 flat_at = MODEL_MATRIX[3].xz;
	vec3 base = bend(flat_at, MODEL_MATRIX[3].y);
	int kind = int(INSTANCE_CUSTOM.z);
	float chance = fract(INSTANCE_CUSTOM.z);
	slot = int(COLOR.r * 255.0 + 0.5);
	vec4 far = reaches[kind];
	float away = structure_distance(flat_at);
	float here = put_there(INSTANCE_CUSTOM.w);
	shown = (1.0 - smoothstep(far.y * 0.86, far.y, away)) * here;
	bool changes = INSTANCE_CUSTOM.y != 0.0;
	if (!IN_SHADOW_PASS) {
		shown *= changes ? smoothstep(200.0, 250.0, away) : smoothstep(far.x * 0.82, far.x, away);
	}
	vec3 point = VERTEX;
	if (changes) {   // from this far: it grows, or sinks into itself
		float size = min(far.w, 40.0);
		float there = INSTANCE_CUSTOM.y > 0.0 ? clamp((world_ticks - INSTANCE_CUSTOM.y) / (times.x + times.y * size), 0.0, 1.0)
				: 1.0 - clamp((world_ticks + INSTANCE_CUSTOM.y) / (times.z + times.w * size), 0.0, 1.0);
		point.y = point.y > 0.0 ? point.y * smoothstep(0.0, 1.0, there) : point.y;
	}
	traits = vec4(INSTANCE_CUSTOM.x, chance, float(kind), 0.0);
	facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	world_pos = base + mat3(MODEL_MATRIX) * point;
	up_there = VERTEX.y;
	NORMAL = normalize((VIEW_MATRIX * vec4(facing, 0.0)).xyz);
	VERTEX = shown <= 0.0 ? vec3(0.0, 0.0, 1e9) : (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
}

void fragment() {
	// (Shadows go all at once: the pixels of their own picture move as the camera does.) The other way round
	// than the detailed model, so one fills the gaps of the other.
	float pattern = screen_pattern(FRAGCOORD.xy);
	float away = length(VERTEX);
	vec4 far = reaches[int(traits.z)];
	if (IN_SHADOW_PASS ? shown < 0.5 : (away / view_scale < far.x * 1.3 ? 1.0 - pattern >= shown + 0.001 : pattern >= shown)) {
		discard;
	}
	vec3 color = palette_color(traits.x, slot);
	float roughness = 0.88;
	if (UV2.y > 0.0) {
		vec2 cell = vec2(UV.x / UV2.y, UV.y / UV2.x);
		vec2 pixel = max(fwidth(UV), vec2(1e-4));
		vec2 number = floor(cell);
		vec2 in_it = (cell - number) * UV2.yx;   // metres
		vec2 from_middle = abs(in_it - vec2(UV2.y * 0.5, 1.6)) - vec2(0.5, 0.7);
		vec2 cover = clamp(0.5 - from_middle / pixel, 0.0, 1.0);
		vec2 frame = clamp(0.5 - (from_middle - 0.1) / pixel, 0.0, 1.0);
		float above = step(0.0, UV.y);
		float plain = smoothstep(0.7, 2.2, max(pixel.x, pixel.y));   // too far for single ones: as much of them as there is
		float glass = mix(cover.x * cover.y, 1.4 / (UV2.x * UV2.y), plain) * above;
		float around = mix(frame.x * frame.y, 1.92 / (UV2.x * UV2.y), plain) * above;
		color = mix(color, palette_color(traits.x, TRIM), around - glass);
		color = mix(color, palette_color(traits.x, GLASS) * 0.6, glass);
		float lit = mix(step(0.62, fract(sin(dot(number + traits.y * 91.0, vec2(12.9898, 78.233)) + facing.x * 3.0) * 43758.5)), 0.38, plain);
		EMISSION = LIT_COLOR * 0.75 * lit * glass * night_at(world_pos);
		roughness = mix(roughness, 0.3, glass);
	}
	if (slot == LAMP) {
		EMISSION = vec3(1.0, 0.72, 0.38) * 5.0 * night_at(world_pos);
	}
	if (abs(facing.y) < 0.6) {
		color *= 1.0 - 0.2 * (1.0 - smoothstep(0.0, 1.1, up_there));
	}
	ALBEDO = color * (1.0 - 0.25 * wetness * smoothstep(-0.2, 0.3, facing.y));
	ROUGHNESS = roughness;
	SPECULAR = 0.2;
	AO = sky_share(facing, up_at(world_pos));
	FOG = world_haze_at(world_pos);
}
