shader_type spatial;
render_mode shadows_disabled, ambient_light_disabled, specular_disabled;
// The sea far from the camera: a plain surface in one colour with the sky and the sun's glitter in
// it and flecks of white (sea_far), gathered where the near sea's whitecaps are. Nothing of what
// lies below shows, so it costs next to nothing.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/sea.gdshaderinc"
#include "res://assets/shaders/cloud_cover.gdshaderinc"

uniform sampler2D sea_air : filter_linear, repeat_disable;   // the wind around (sea_roughness_at)

uniform float lod_range = 134.4;        // as in water.gdshader

varying vec3 world_pos;
varying vec2 flat_place;

void vertex() {
	vec3 corner = MODEL_MATRIX[3].xyz;
	float cell = MODEL_MATRIX[0].x;
	vec2 flat_at = corner.xz + VERTEX.xz * cell;
	float blend = clamp((sea_detail_distance(flat_at) / (lod_range * cell) - 0.85) / 0.15, 0.0, 1.0);
	flat_at -= fract(VERTEX.xz * 0.5) * 2.0 * cell * blend;
	flat_place = flat_at;
	world_pos = bend(flat_at, 0.0);
	VERTEX = (world_pos - corner) / cell;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	ALBEDO = vec3(0.0);
	SPECULAR = 0.0;
	vec3 up = up_at(world_pos);
	vec3 eye = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
	float rough = sea_roughness_at(sea_air, flat_place);
	EMISSION = sea_far(up, eye, flat_place, length(fwidth(world_pos)), rough, sea_cap_patches(flat_place), sea_wind_way(sea_air, flat_place));
	float glint = sea_far_glint(up, eye, rough);
	if (glint > 0.002) {
		EMISSION += vec3(1.0, 0.94, 0.82) * glint * sun_glitter_at(flat_place);
	}
	if (!(EMISSION.r + EMISSION.g + EMISSION.b < 60.0)) {   // never a broken value (water.gdshader)
		EMISSION = sea_light(up, flat_place);
	}
	FOG = world_haze_at(world_pos);
}
