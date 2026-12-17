shader_type spatial;
render_mode cull_disabled, shadows_disabled;
// The whole planet as a picture on a sphere, a little below sea level. It shows wherever there
// are no tiles of ground or sea: past the view distance, and everywhere from space.
// Every world lies on the same Earth-sized sphere. Seen from near the ground a smaller one
// repeats; from space its picture is stretched until it fits around the planet once.
// The mesh is a disc around the place below the camera: x, z = direction, y = 0 there, 1 at the rim.

#include "res://assets/shaders/world_common.gdshaderinc"

uniform float below = 400.0;            // metres under the sea
uniform float reach = 0.1;              // how far around the planet the disc goes, in radians
uniform float even_rings : hint_range(0.0, 1.0) = 0.0;   // near the ground most rings are close by
uniform sampler2D net_picture : source_color, filter_linear_mipmap, repeat_disable;   // square (net.h), alpha = land
uniform vec2 net_at;                    // the camera's place on it
uniform float net_side = 225000.0;      // metres
uniform sampler2D picture : source_color, filter_linear_mipmap, repeat_enable;        // unrolled
uniform mat3 turn = mat3(1.0);          // from the camera's place (x, up, z) to directions on the map
uniform float shrink = 1.0;             // how many times larger the map is than it is shown
uniform float from_space : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D cloud_cover : filter_linear_mipmap, repeat_enable;
uniform float clouds = 0.0;             // 0 = none shown (they are still drawn as real shapes), 1 = all
uniform sampler2D net_weather : filter_linear, repeat_disable;   // UnpWeather.whole_picture()
uniform sampler2D weather : filter_linear, repeat_enable;        // the same unrolled
uniform float cloud_drift = 0.0;
uniform vec3 cloud_color = vec3(0.9);

varying vec3 offset;       // from the place under the camera, its up being +y
varying vec3 world_pos;

vec3 from_net(vec2 uv, vec2 dx, vec2 dy, out float land) {
	vec2 square = floor(uv);
	uv -= square;
	bool turned = mod(square.x + square.y, 2.0) > 0.5;   // every other square is upside down
	vec4 color = textureGrad(net_picture, turned ? 1.0 - uv : uv, dx, dy);
	land = color.a;
	return color.rgb;
}

vec4 weather_at(vec2 uv, vec3 direction) {
	vec2 square = floor(uv);
	uv -= square;
	vec4 near = textureLod(net_weather, mod(square.x + square.y, 2.0) > 0.5 ? 1.0 - uv : uv, 0.0);
	vec2 at = vec2(atan(-direction.z, direction.x) / 6.2831853 + 0.5, 0.5 - asin(clamp(direction.y, -1.0, 1.0)) / 3.1415927);
	return mix(near, textureLod(weather, at, 0.0), from_space);
}

float cover_at(vec3 direction, float level) {
	vec3 weight = direction * direction;
	weight *= weight;
	vec3 p = direction * 0.8 + vec3(cloud_drift, 0.0, -cloud_drift);
	float cover = textureLod(cloud_cover, p.yz, level).r * weight.x + textureLod(cloud_cover, p.xz, level).r * weight.y
			+ textureLod(cloud_cover, p.xy, level).r * weight.z;
	return cover / (weight.x + weight.y + weight.z);
}

void vertex() {
	float angle = reach * mix(pow(VERTEX.y, 4.0), VERTEX.y, even_rings);
	float radius = PLANET_RADIUS - below;
	float half_sine = 0.5 * angle * sinc(0.5 * angle);
	offset = vec3(VERTEX.x * radius * angle * sinc(angle), -below - radius * 2.0 * half_sine * half_sine, VERTEX.z * radius * angle * sinc(angle));
	VERTEX = offset - vec3(0.0, world_view.w, 0.0);   // the mesh sits at the camera
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	float flat_length = length(offset.xz);
	vec2 bearing = flat_length > 0.001 ? offset.xz / flat_length : vec2(1.0, 0.0);
	float angle = atan(flat_length, PLANET_RADIUS + offset.y);
	vec2 uv = net_at + bearing * angle * (PLANET_RADIUS / net_side);
	float land;
	vec3 color = from_net(uv, dFdx(uv), dFdy(uv), land);

	float map_angle = angle * shrink;
	vec3 direction = turn * vec3(bearing.x * sin(map_angle), cos(map_angle), bearing.y * sin(map_angle));
	float per_pixel = max(length(dFdx(direction)), length(dFdy(direction)));
	if (from_space > 0.0) {
		vec2 at = vec2(atan(-direction.z, direction.x) / 6.2831853 + 0.5, 0.5 - asin(clamp(direction.y, -1.0, 1.0)) / 3.1415927);
		float level = log2(max(per_pixel * float(textureSize(picture, 0).x) / 6.2831853, 1.0));
		vec4 whole = textureLod(picture, at, level);
		color = mix(color, whole.rgb, from_space);
		land = mix(land, whole.a, from_space);
	}
	vec3 up = up_at(world_pos);
	vec3 to_eye = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
	vec3 water = sea_light(to_eye, up, vec2(0.0));
	float cover = 0.0;
	float storm = 0.0;
	if (clouds > 0.0) {
		// Two patterns of different size, so they aren't seen to repeat.
		float n = cover_at(direction, log2(max(per_pixel * 0.8 * 512.0, 1.0))) * 0.6
				+ cover_at(direction.yzx * 3.1, log2(max(per_pixel * 2.5 * 512.0, 1.0))) * 0.4;
		vec4 here = weather_at(uv, direction);
		float edge = 0.5 + 0.14 * log((1.004 - here.r) / (here.r + 0.004));
		cover = smoothstep(edge - 0.06, edge + 0.22, n) * 0.92 * clouds;
		storm = here.b;
	}
	ALBEDO = mix(color * land, cloud_color * (1.0 - 0.3 * storm), cover);
	EMISSION = water * (1.0 - land) * (1.0 - cover);
	NORMAL = normalize((VIEW_MATRIX * vec4(up, 0.0)).xyz);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	FOG = world_haze_at(world_pos);
}
