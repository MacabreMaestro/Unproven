shader_type spatial;
// People (HumanBody): skin, underwear and hair, by the red of the mesh's colour (0, 1/255, 2/255).
// Light wraps a little round the shaded side, as it does on skin, so the body isn't half black in low
// sun. The sun's shadow of the body is cast from a little behind it: the world's shadow bias is set
// for the ground, and on a body this small its large flat faces would speckle with their own shadow.

uniform vec3 skin : source_color = vec3(0.74, 0.53, 0.38);
uniform vec3 cloth : source_color = vec3(0.52, 0.56, 0.64);
uniform vec3 hair : source_color = vec3(0.14, 0.1, 0.08);
uniform float shadow_bias = 0.6;   // metres, from the hips up (less down to the feet)

void vertex() {
	// Only the sun's shadow is drawn with a projection that has no perspective. There the body is
	// pushed away from the sun, along its rays: its shadow on the ground keeps its shape, but it
	// doesn't fall on the body itself. The feet aren't pushed, so the shadow still meets them.
	if (PROJECTION_MATRIX[3][3] == 1.0) {
		vec3 away = -INV_VIEW_MATRIX[2].xyz;   // the way the sun shines, in the world
		float push = shadow_bias * smoothstep(0.0, 0.8, VERTEX.y);   // the feet are at 0
		VERTEX += inverse(mat3(MODEL_MATRIX)) * away * push;
	}
}

void fragment() {
	float paint = round(COLOR.r * 255.0);
	float worn = step(0.5, paint) * step(paint, 1.5);
	float haired = step(1.5, paint);
	ALBEDO = mix(mix(skin, cloth, worn), hair, haired);
	ROUGHNESS = mix(0.6, 0.92, max(worn, haired));
	SPECULAR = mix(0.4, 0.2, max(worn, haired));
}

void light() {
	float facing = dot(NORMAL, LIGHT);
	float wrapped = clamp((facing + 0.2) / 1.2, 0.0, 1.0);
	// Faces the light only grazes would still speckle: they get little light anyway.
	float shadow = mix(1.0, ATTENUATION, smoothstep(0.1, 0.5, facing));
	DIFFUSE_LIGHT += wrapped * shadow * LIGHT_COLOR / PI;
	// A soft highlight, as skin has.
	vec3 half_way = normalize(LIGHT + VIEW);
	float power = mix(48.0, 6.0, ROUGHNESS);
	float shine = pow(max(dot(NORMAL, half_way), 0.0), power) * (power + 2.0) / 8.0;
	SPECULAR_LIGHT += shine * max(facing, 0.0) * ATTENUATION * LIGHT_COLOR * mix(0.08, 0.02, ROUGHNESS) / PI;
}
