shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert, vertex_lighting, shadows_disabled, specular_disabled;
// One puff of smoke (SmokePlume): a soft, lit billboard of a GPU particle, faded where it meets the
// ground. Drawn after the clouds (which are laid over the picture as a whole, clouds_on_screen),
// so a cloud farther away never paints over it; where a cloud is nearer than the puff, the puff
// fades behind it as much as that cloud covers.

#include "res://assets/shaders/world_common.gdshaderinc"

global uniform sampler2D world_clouds : filter_linear, repeat_disable;   // the clouds' picture (CloudLayer)
global uniform float world_cloud_strength;   // 0: no clouds drawn like that (high up, under water)

uniform vec4 albedo : source_color = vec4(0.22, 0.21, 0.2, 0.55);
uniform sampler2D puff : source_color, filter_linear_mipmap, repeat_disable;
uniform float proximity_fade_distance = 10.0;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

void vertex() {
	// Facing the camera, turned by the particle's angle (as BILLBOARD_PARTICLES).
	mat4 facing = mat4(normalize(INV_VIEW_MATRIX[0]), normalize(INV_VIEW_MATRIX[1]), normalize(INV_VIEW_MATRIX[2]), MODEL_MATRIX[3]);
	float a = INSTANCE_CUSTOM.x;
	facing = facing * mat4(vec4(cos(a), -sin(a), 0.0, 0.0), vec4(sin(a), cos(a), 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * facing;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec4 tex = texture(puff, UV) * COLOR;
	ALBEDO = albedo.rgb * tex.rgb;
	float alpha = albedo.a * tex.a;
	// Soft where it meets the ground.
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, textureLod(depth_texture, SCREEN_UV, 0.0).r, 1.0);
	scene.xyz /= scene.w;
	alpha *= clamp(1.0 - smoothstep(scene.z + proximity_fade_distance, scene.z, VERTEX.z), 0.0, 1.0);
	// Behind a nearer cloud (b: its distance in km, a: how much of the view it covers).
	vec4 cloud = textureLod(world_clouds, SCREEN_UV, 0.0);
	float away = length(VERTEX) / space_shrink();
	alpha *= 1.0 - cloud.a * world_cloud_strength * smoothstep(0.8, 1.2, away / max(cloud.b * 1000.0, 1.0));
	ALPHA = alpha;
}
