shader_type spatial;
// People (HumanBody): by the red of the mesh's colour (0 to 5/255): skin, underwear, hair, the mouth,
// a shirt, trousers (the clothes are meshes of their own, HumanBody.wear()). The blue says which
// clothes cover a triangle of the body (bits: 1 the shirt, 2 the trousers): those `covered` (the
// clothes worn) shrink to nothing, so no skin comes through the clothes over it.
// Light falls on them as on everything else (world_common: sky_share). The sun's shadow of the body is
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
	vec3 at = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	AO = sky_share((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz, up_at(at));
	FOG = world_haze_at(at);   // the air between, as on everything else
	ROUGHNESS = rough;
	SPECULAR = mix(0.25, 0.12, step(0.8, rough));
}
