shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, shadows_disabled, cull_disabled, fog_disabled;
// Adds the clouds (clouds.gdshader) to the picture: in front of what is behind them, hidden by what
// is nearer, and fading into the air with distance. Also their shadows on everything below, and
// the sun's rays between them.

#include "res://assets/shaders/world_common.gdshaderinc"
#include "res://assets/shaders/cloud_cover.gdshaderinc"

uniform sampler2D clouds : filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 sun_color = vec3(1.0);
uniform vec3 sky_color = vec3(0.5);
uniform float strength = 1.0;
uniform mat3 to_local = mat3(1.0);   // around the camera's place, +y up
uniform float eye = 2.0;
uniform vec2 sun_at = vec2(0.5);     // where the sun is on the screen
uniform float rays = 0.0;            // 0 = it isn't in front of the camera
uniform float shade = 0.5;           // how much of the light a cloud takes away
uniform float shade_here = 0.0;      // share of that already missing from the light (bad weather)

const float FURTHEST = 250000.0;     // beyond it is the sky or the planet's picture

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

// How much of a cloud is between the sun and a place seen `ray * away` from the camera.
float cloud_shadow(vec3 ray, float away) {
	vec3 local = to_local * ray * away;
	float altitude = eye + local.y + dot(local.xz, local.xz) / (2.0 * PLANET_RADIUS);
	if (altitude > CLOUD_TOP) {
		return 0.0;
	}
	vec3 sun = to_local * world_sun_direction;
	vec2 at = local.xz + sun.xz * max(CLOUD_BOTTOM + 500.0 - altitude, 0.0) / max(sun.y, 0.12);
	vec4 weather = weather_near(at, 0.0);
	float body = cloud_body(at, weather.r, 1.5);
	return max(body, 0.9 * smoothstep(0.1, 0.4, weather.b)) * (1.0 - smoothstep(CLOUD_BOTTOM, CLOUD_TOP, altitude));
}

void fragment() {
	// A small blur takes away the grain of the steps.
	vec2 pixel = 1.0 / vec2(textureSize(clouds, 0));
	vec3 sum = vec3(0.0);
	float cover = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec4 c = textureLod(clouds, SCREEN_UV + vec2(float(x), float(y)) * pixel, 0.0);
			float weight = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0) / 16.0;
			sum += c.rgb * c.a * weight;
			cover += c.a * weight;
		}
	}
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_texture, SCREEN_UV).r, 1.0);
	float behind = abs(scene.w) > 1e-12 ? length(scene.xyz / scene.w) : 1e12;
	vec4 view_ray = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 0.5, 1.0);
	vec3 ray = normalize((INV_VIEW_MATRIX * vec4(view_ray.xyz / view_ray.w, 0.0)).xyz);

	// The sea near the camera is see-through, so the depth there is that of its floor.
	if (world_view.w > 0.0) {
		float sine = (PLANET_RADIUS + world_view.w) * dot(ray, up_at(world_view.xyz));
		float c = world_view.w * (2.0 * PLANET_RADIUS + world_view.w);
		if (sine < 0.0 && sine * sine > c) {
			behind = min(behind, c / (sqrt(sine * sine - c) - sine));
		}
	}

	// `color` goes on top of what is there, which keeps `stay` of its light.
	vec3 color = vec3(0.0);
	float stay = 1.0;
	float hazy = 1.0;
	if (behind < FURTHEST) {
		hazy = world_haze_at(world_view.xyz + ray * behind).a;
		stay = min(1.0, (1.0 - shade * cloud_shadow(ray, behind)) / (1.0 - shade * shade_here));
		stay = mix(stay, 1.0, hazy);
	}
	if (cover > 0.003) {
		vec3 c = sum / cover;
		float away = c.b * 1000.0;
		vec3 at = world_view.xyz + ray * away;
		vec4 air = world_haze_at(at);
		vec3 cloud = (sun_color * c.r + sky_color * c.g) * light_at(up_at(at));
		float part = cover * strength * (1.0 - 0.8 * air.a) * smoothstep(0.8, 1.2, behind / max(away, 1.0));
		color = mix(cloud, air.rgb, air.a) * part;
		stay *= 1.0 - part;
	}
	// Rays of sunlight between clouds. Low sun (dawn, dusk): they fan out wide across the sky and
	// are strongest when the sun is just behind a cloud's edge. Not on low quality.
	float sun_height = dot(world_sun_direction, up_at(world_view.xyz));
	float twilight = 1.0 - smoothstep(0.04, 0.3, sun_height);
	float toward = rays > 0.0 && world_quality > 0.5 ? pow(max(dot(ray, world_sun_direction), 0.0), mix(9.0, 2.5, twilight)) * rays : 0.0;
	if (toward > 0.01) {
		// How much of the sun's own patch of sky is covered: partly is when rays show best.
		float hidden = 0.0;
		for (int k = 0; k < 4; k++) {
			float a = float(k) * 1.5707963;
			hidden += textureLod(clouds, sun_at + vec2(cos(a), sin(a)) * 0.04, 0.0).a;
		}
		hidden *= 0.25;
		float partly = 0.25 + 3.0 * hidden * (1.0 - hidden);
		// Where the sky between here and the sun is open, light falls into the air.
		float start = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
		float open = 0.0;
		for (int i = 0; i < 12; i++) {
			open += 1.0 - textureLod(clouds, mix(SCREEN_UV, sun_at, (float(i) + start) / 12.0), 0.0).a;
		}
		open /= 12.0;
		float shaft = mix(open * (1.0 - open) * 0.55, open * 0.35, twilight * min(hidden * 4.0, 1.0));
		// Only as much as there is air in front of what is seen: on the ground close by it would look
		// like a low orange fog.
		float air = smoothstep(400.0, 9000.0, behind);
		color += sun_color * toward * shaft * partly * mix(1.0, 1.8, twilight) * smoothstep(0.02, 0.3, hazy * 3.0 + twilight) * air;
	}
	float alpha = max(1.0 - stay, color.r + color.g + color.b > 0.0001 ? 0.02 : 0.0);
	if (alpha < 0.002) {
		discard;
	}
	ALBEDO = color / alpha;
	ALPHA = alpha;
}
