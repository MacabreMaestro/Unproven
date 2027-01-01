shader_type spatial;
render_mode cull_disabled;
// The roofs of caves under the sea (SeaCaves): rock in flat facets, as the sea floor around them
// (terrain.gdshader) shows it.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
varying vec3 world_pos;
varying vec3 model_pos;

void vertex() {
	model_pos = VERTEX;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	facet = dot(facet, VIEW) < 0.0 ? -facet : facet;
	NORMAL = facet;
	vec3 side = abs((INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz);
	vec2 at = side.y > 0.6 ? model_pos.xz : (side.x > side.z ? model_pos.zy : model_pos.xy);
	float fine = texture(noise, at * 0.2).r * 0.6 + texture(noise, at * 0.04).r * 0.4;
	float growth = smoothstep(0.5, 0.7, texture(noise, at * 0.07 + 0.4).r) * smoothstep(0.4, 0.8, side.y);
	vec3 color = mix(vec3(0.045, 0.045, 0.05), vec3(0.135, 0.125, 0.115), fine);
	ALBEDO = mix(color, vec3(0.06, 0.09, 0.05), growth * 0.7);   // weeds on top
	AO = sky_share((INV_VIEW_MATRIX * vec4(facet, 0.0)).xyz, up_at(world_pos));
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
	FOG = world_haze_at(world_pos);
}
