shader_type spatial;
render_mode depth_draw_always, cull_back;
// Glass blocks: the scene behind is refracted (screen-space, bent by the surface normal and a
// faint waviness), lightly tinted, a little darker toward the edges where light crosses more
// glass, with Fresnel: more reflection at grazing angles. Sky/sun reflections come from the
// normal specular lighting (ALBEDO is black, so only reflections + what's behind show).

uniform vec3 tint : source_color = vec3(0.84, 0.94, 0.97);
uniform float refraction_strength = 0.03;
uniform float edge_darkening : hint_range(0.0, 1.0) = 0.4;
uniform sampler2D waviness : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;

varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;   // unit box: -0.5..0.5
}

void fragment() {
	vec3 wave = texture(waviness, UV * 0.7).rgb;
	NORMAL_MAP = wave;
	NORMAL_MAP_DEPTH = 0.12;

	// Bend what's behind by the (view-space) normal + waviness.
	vec2 bend = NORMAL.xy * refraction_strength + (wave.xy * 2.0 - 1.0) * refraction_strength * 0.3;
	vec3 behind = textureLod(screen_texture, clamp(SCREEN_UV - bend, vec2(0.001), vec2(0.999)), 0.0).rgb;

	// Edge factor: the second-largest |coordinate| reaches 1 along the box's edges.
	vec3 a = abs(local_pos) * 2.0;
	float second = a.x + a.y + a.z - max(a.x, max(a.y, a.z)) - min(a.x, min(a.y, a.z));
	float edge = smoothstep(0.84, 0.99, second);

	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = 0.04 + 0.96 * pow(1.0 - facing, 5.0);

	vec3 transmitted = behind * tint * (1.0 - edge * edge_darkening);
	ALBEDO = vec3(0.0);
	EMISSION = transmitted * (1.0 - fresnel);
	METALLIC = 0.0;
	SPECULAR = 0.5;
	ROUGHNESS = 0.03;
}
