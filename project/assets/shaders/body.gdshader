shader_type spatial;
// People (HumanBody): skin, and their underwear where the mesh's colour has red (paint 1: 1/255).
// Light wraps a little round the shaded side, as it does on skin, so the body isn't half black in low
// sun. Where the light only grazes the skin, the body's shadow on itself is left out: a lit world's
// shadow bias is set for the ground, and on a body that small it speckles every surface the light
// grazes. Those surfaces get little light anyway, so the real shadows (of trees, of a roof) still show.

uniform vec3 skin : source_color = vec3(0.74, 0.53, 0.38);
uniform vec3 cloth : source_color = vec3(0.52, 0.56, 0.64);

void fragment() {
	float worn = step(0.5 / 255.0, COLOR.r);
	ALBEDO = mix(skin, cloth, worn);
	ROUGHNESS = mix(0.6, 0.92, worn);
	SPECULAR = mix(0.4, 0.2, worn);
}

void light() {
	float facing = dot(NORMAL, LIGHT);
	float wrapped = clamp((facing + 0.2) / 1.2, 0.0, 1.0);
	float shadow = mix(1.0, ATTENUATION, smoothstep(0.0, 0.35, facing));
	DIFFUSE_LIGHT += wrapped * shadow * LIGHT_COLOR / PI;
	// A soft highlight, as skin has.
	vec3 half_way = normalize(LIGHT + VIEW);
	float power = mix(48.0, 6.0, ROUGHNESS);
	float shine = pow(max(dot(NORMAL, half_way), 0.0), power) * (power + 2.0) / 8.0;
	SPECULAR_LIGHT += shine * max(facing, 0.0) * ATTENUATION * LIGHT_COLOR * mix(0.08, 0.02, ROUGHNESS) / PI;
}
