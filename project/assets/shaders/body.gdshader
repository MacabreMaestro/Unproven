shader_type spatial;
// People (HumanBody): by the red of the mesh's colour (0 to 5/255): skin, underwear, hair, the mouth,
// a shirt, trousers (the clothes are meshes of their own, HumanBody.wear()). The blue says which
// clothes cover a triangle of the body (bits: 1 the shirt, 2 the trousers): those `covered` (the
// clothes worn) shrink to nothing, so no skin comes through the clothes over it.
// Light wraps a little round the shaded side, as it does on skin, so the body isn't half black in low
// sun. The light of the sky comes from above: faces turned down get less of it, so under a grey sky
// (where it is all the light there is) the body still has its shape. The sun's shadow of the body is
// cast from a few centimetres behind it: the world's shadow bias is set for the ground, and on a body
// this small its flat faces would speckle with their own shadow. The air between it and the camera
// (haze, storm, under water) is the world's own (world_common).
// The mesh's green says how much of a corner is the head and neck: in first person the camera's view
// folds them down into a smooth cap over the neck (the sun's shadow still has its head).

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 skin : source_color = vec3(0.74, 0.53, 0.38);
uniform vec3 cloth : source_color = vec3(0.52, 0.56, 0.64);
uniform vec3 hair : source_color = vec3(0.14, 0.1, 0.08);
uniform vec3 shirt : source_color = vec3(0.52, 0.56, 0.64);
uniform vec3 trousers : source_color = vec3(0.22, 0.26, 0.34);
uniform int covered = 0;   // the bits of the clothes worn (HumanBody.COVERS)
uniform float shadow_bias = 0.12;   // metres
uniform float first_person = 0.0;   // 1: the player's own body seen from inside its head
uniform vec3 neck_point = vec3(0.0, 1.46, 0.03);   // in the mesh's frame (HumanBody)
uniform vec3 neck_up = vec3(0.0, 1.0, 0.0);

void vertex() {
	// Under clothes worn: to nothing (each corner is one triangle's, so the triangle goes).
	// For the sun's shadow the body is pushed a little away from the sun, along its rays: its
	// shadow keeps its shape.
	if ((int(round(COLOR.b * 255.0)) & covered) != 0) {
		VERTEX = vec3(0.0);
	} else if (IN_SHADOW_PASS) {
		vec3 away = -INV_VIEW_MATRIX[2].xyz;   // the way the sun shines, in the world
		VERTEX += inverse(mat3(MODEL_MATRIX)) * away * shadow_bias;
	} else if (first_person > 0.5) {
		float fold = min(COLOR.g * 3.0, 1.0);   // all of the jaw, to a few centimetres down the neck
		VERTEX = mix(VERTEX, neck_point, fold);
		NORMAL = normalize(mix(NORMAL, neck_up, fold));
	}
}

void fragment() {
	int paint = int(round(COLOR.r * 255.0));
	vec3 colour = skin;
	float rough = 0.6;
	if (paint == 1) {
		colour = cloth;
		rough = 0.92;
	} else if (paint == 2) {
		colour = hair;
		rough = 0.92;
	} else if (paint == 3) {
		colour = skin * vec3(0.18, 0.1, 0.1);   // inside the mouth
	} else if (paint == 4) {
		colour = shirt;
		rough = 0.92;
	} else if (paint == 5) {
		colour = trousers;
		rough = 0.92;
	}
	ALBEDO = colour;
	vec3 up = normalize(MODEL_MATRIX[1].xyz);
	vec3 facing_up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	AO = 0.42 + 0.58 * pow(0.5 + 0.5 * dot(facing_up, up), 1.5);   // the sky's light, from above
	FOG = world_haze_at((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);   // the air between, as on everything else
	ROUGHNESS = rough;
	SPECULAR = mix(0.25, 0.1, step(0.8, rough));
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
