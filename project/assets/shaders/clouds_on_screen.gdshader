shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, shadows_disabled, cull_disabled, fog_disabled;
// Adds the clouds (clouds.gdshader) to the picture: in front of what is behind them, hidden by what
// is nearer, and fading into the air with distance. Also their shadows on everything below, the
// sun's rays between them and between the leaves, hills and buildings near the camera, the fog on
// the ground and the haze of the rain around the camera.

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
uniform float near_rays = 0.0;       // beams through gaps in what is near (LightingRig.beam_strength); 0: none
uniform float shade = 0.5;           // how much of the light a cloud takes away
uniform float shade_here = 0.0;      // share of that already missing from the light (bad weather, a cloud over the sun)

uniform float foggy = 0.0;           // 1: there is fog somewhere around
uniform float raining = 0.0;         // at the camera
uniform float in_fog = 0.0;          // 0..1: how much of the sun fog hides at the camera
uniform vec3 fog_sun = vec3(1.0);    // the sun's light on top of the fog

// From high up the clouds are flat: the same patterns in the same places, filled in from the weather
// of the whole world (UnpWeather.whole_picture), which repeats with the land. Higher up they grow
// with the map and turn into the globe with it (world_globe).
uniform sampler2D globe_weather : filter_linear_mipmap, repeat_enable;   // the same as a world map (UnpWorldMap.unroll)
uniform float flat_clouds = 0.0;     // 0..1
uniform float pixel_angle = 0.001;
uniform sampler2D net_weather : filter_linear_mipmap, repeat_disable;
uniform vec2 net_at = vec2(0.5);     // the camera's place on it
uniform float net_side = 225000.0;

vec4 clouds_from_space(vec3 ray) {
	vec3 local = to_local * ray;
	float sine = local.y * (PLANET_RADIUS + eye);
	float square = sine * sine - (eye - 2400.0) * (2.0 * PLANET_RADIUS + eye + 2400.0);
	if (sine >= 0.0 || square <= 0.0) {
		return vec4(0.0);
	}
	float away = -sine - sqrt(square);
	vec3 there = vec3(0.0, PLANET_RADIUS + eye, 0.0) + local * away;
	float around = length(there.xz);
	vec2 bearing = around > 0.01 ? there.xz / around : vec2(1.0, 0.0);
	float angle = atan(around, there.y);
	vec2 flat_at = bearing * angle * PLANET_RADIUS;
	float metres = away * pixel_angle / max(sqrt(square) / (PLANET_RADIUS + 2400.0), 0.08);
	vec2 uv = net_at + flat_at / net_side;
	vec4 weather = vec4(0.0);
	float globe_part = globe_share();
	if (globe_part < 0.999) {
		vec2 square_at = floor(uv);
		vec2 in_square = uv - square_at;
		float level = log2(max(metres / net_side * float(textureSize(net_weather, 0).x), 1.0));
		weather = textureLod(net_weather, mod(square_at.x + square_at.y, 2.0) > 0.5 ? 1.0 - in_square : in_square, level);
	}
	if (globe_part > 0.0) {
		vec3 seen = globe_direction(bearing, angle);
		vec4 whole = globe_picture_at(globe_weather, seen, metres / PLANET_RADIUS);   // radians a pixel covers
		weather = mix(weather, whole, globe_part);
	}
	float blur = log2(max(metres * broad_turns * float(textureSize(cover_map, 0).x), 1.0));
	float body = cloud_body(flat_at, weather.r, min(blur, 6.0));
	body = mix(body, weather.r * 0.7, smoothstep(2.5, 5.0, blur));   // too fine to see: only how much of them there is
	body = mix(body, smoothstep(0.5, 0.85, weather.r) * 0.85, globe_part);   // the globe's own clouds: the shapes of the map's would repeat on it
	vec3 world_up = up_at(world_view.xyz + ray * away);
	float sunlit = smoothstep(-0.06, 0.35, dot(world_up, world_sun_direction));
	vec3 color = (sun_color * 0.5 + sky_color * 0.35) * (sunlit + 0.004) * (1.0 - 0.3 * weather.b);
	vec4 air = world_haze_at(world_view.xyz + ray * away);
	// The further out, the thinner: one should always make out the continents under them.
	float thin = mix(1.0, 0.18, smoothstep(250000.0, 2500000.0, eye));
	return vec4(mix(color * 1.25, air.rgb, air.a), body * 0.9 * thin * flat_clouds);
}

const float FURTHEST = 250000.0;     // beyond it is the sky or the planet's picture

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

// How much of a cloud is between the sun and a place seen `ray * away` from the camera.
float cloud_shadow(vec3 ray, float away) {
	vec3 local = to_local * ray * away;
	float altitude = eye + local.y + dot(local.xz, local.xz) / (2.0 * PLANET_RADIUS);
	return cloud_before_sun(local.xz, altitude, to_local * world_sun_direction);
}

// How much of the view gets through the rain near the camera: in a downpour the haze begins a few
// hundred metres away (half the view is gone at about 230 m). Further away the rain is drawn as
// curtains, by clouds.gdshader. Inside the clouds it thins out the higher one is, as the rain does.
float through_rain(vec3 local, float behind, float start) {
	float far = min(behind, 3000.0);
	float depth = 0.0;
	for (int i = 0; i < 4; i++) {
		float t = far * (float(i) + start) * 0.25;
		float rain = weather_near(local.xz * t, 1.0).g;
		float altitude = eye + local.y * t;
		depth += rain * sqrt(rain) * (1.0 - smoothstep(CLOUD_BOTTOM, CLOUD_BOTTOM + max((CLOUD_TOP - CLOUD_BOTTOM) * 0.8 * rain, 1.0), altitude));
	}
	return exp(-depth * 0.25 * far / 330.0);
}

// The same for the fog. It fills the low places up to an altitude that follows the land (air_map),
// in patches; hills and mountains stand out of it. Its top rolls slowly. Mist is thin: never a wall
// however far one looks through it. Thick fog hides all there is, the sun too (CloudLayer._fog_before_sun
// works the same out for the camera). Returns what gets through, light and shadow of the swells, how far
// away the fog is that one sees.
vec3 through_fog(vec3 local, float behind, float start) {
	float curve = (1.0 - local.y * local.y) / (2.0 * (PLANET_RADIUS + eye));
	float end = min(behind, 40000.0);
	float end_altitude = eye + end * local.y + end * end * curve;
	float top = max(air_near(vec2(0.0)).g, air_near(local.xz * end).g) + 40.0;
	if (eye > top && end_altitude > top) {
		return vec3(1.0, 0.0, 0.0);
	}
	float from = eye > top ? end * (eye - top) / (eye - end_altitude) : 0.0;
	float to = end_altitude > top ? end * (top - eye) / (end_altitude - eye) : end;
	to = min(to, from + 15000.0);
	int count = world_quality > 0.5 ? 10 : 5;
	float depth = 0.0;
	float last = 0.0;
	float most = 0.0;   // the thickest fog on the way
	float swells = 0.0;  // light and shadow of the swells on its top, where the view first meets it
	float met = 0.0;
	float away = 0.0;
	float flow = world_state.x;   // s, wrapped every hour: the rolls move by whole turns of the pattern in that time
	for (int i = 0; i < count; i++) {
		// Closer together near the camera if it is in the fog.
		float s = float(i + 1) / float(count);
		s = eye > top ? s : s * s;
		float t = from + (to - from) * mix(last, s, start);
		vec2 flat_at = local.xz * t;
		vec4 air = air_near(flat_at);
		if (air.r > 0.005) {
			float lumps = textureLod(cover_map, (broad_at + flat_at * broad_turns) * 2.0, clamp(log2(t / 10000.0), 0.0, 5.0)).r;
			float thick = air.r * smoothstep(0.62 - 0.9 * air.r, 0.78 - 0.5 * air.r, lumps);
			// The top: broad swells, and smaller ones that roll along with time.
			vec2 rolls = (broad_at + flat_at * broad_turns) * 23.0;
			float swell = textureLod(cover_map, rolls + vec2(flow / 900.0, flow / 1800.0), clamp(log2(t / 1500.0), 0.0, 5.0)).r
					- textureLod(cover_map, rolls * 0.6 - vec2(flow / 1800.0, -flow / 1200.0), clamp(log2(t / 2500.0), 0.0, 5.0)).r;
			float lid = air.g + (lumps - 0.5) * 80.0 + swell * 40.0;
			most = max(most, air.r);
			float altitude = eye + t * local.y + t * t * curve;
			float inside = thick * (1.0 - smoothstep(lid - 80.0, lid, altitude));
			swells += swell * inside * (1.0 - met);
			float meets = max(met, min(inside * 3.0, 1.0));
			away += t * (meets - met);
			met = meets;
			depth += thick * inside * (s - last);
		}
		last = s;
	}
	float seen_through = exp(-depth * (to - from) * 0.025);
	return vec3(1.0 - (1.0 - seen_through) * mix(0.35, 0.99, smoothstep(0.05, 0.45, most)), clamp(swells, -1.0, 1.0), away / max(met, 0.001));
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
	// Where nothing is drawn (depth 0) there is sky, endlessly far. The far end of the view is no
	// distance to go by: it is a plane, nearer in the middle of the screen than at its edges.
	float depth = texture(depth_texture, SCREEN_UV).r;
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	float behind = depth > 0.0 && abs(scene.w) > 1e-12 ? length(scene.xyz / scene.w) / space_shrink() : 1e12;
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
		// Out of the shadow it may be lighter than here: under a cloud the sun is dimmed everywhere.
		stay = min(1.35, (1.0 - shade * cloud_shadow(ray, behind)) / (1.0 - shade * shade_here));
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
	// Beams through gaps near the camera: where leaves, hills or buildings stand against the sky
	// toward the sun, its light streams from the gaps across the air in front of them. They point
	// away from the sun on the screen, so they lie as its light does. Not on low quality.
	float toward_gaps = near_rays > 0.0 && world_quality > 0.5 && behind < 6000.0 ? pow(max(dot(ray, world_sun_direction), 0.0), 2.0) * near_rays * world_state.z : 0.0;
	if (toward_gaps > 0.004) {
		float first = fract(52.9829189 * fract(dot(FRAGCOORD.xy + 17.0, vec2(0.06711056, 0.00583715))));
		float open = 0.0;
		float counted = 0.0;
		for (int i = 0; i < 16; i++) {
			float s = (float(i) + first) / 16.0;
			vec2 uv = mix(SCREEN_UV, sun_at, s);
			if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
				break;   // beyond the screen nothing is known
			}
			vec4 there = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, textureLod(depth_texture, uv, 0.0).r, 1.0);
			float far = abs(there.w) > 1e-12 ? -there.z / there.w : 1e12;
			float weight = 1.0 - 0.7 * s;   // gaps close by on the screen count most
			open += (far > 8000.0 ? 1.0 : 0.0) * weight;
			counted += weight;
		}
		open = counted > 0.0 ? open / counted : 0.0;
		// As much as there is air in front of what is seen (damp air shows them over less).
		float air = 1.0 - exp(-behind * mix(0.012, 0.04, clamp(near_rays - 0.3, 0.0, 1.0)));
		color += sun_color * toward_gaps * open * air * 0.35;
	}
	float grain = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	vec3 local = to_local * ray;
	if (raining > 0.01) {
		float clear = mix(1.0, through_rain(local, behind, grain), strength);
		color = mix(sky_color * 0.55 * light_at(up_at(world_view.xyz)), color, clear);
		stay *= clear;
	}
	if (foggy > 0.5) {
		vec3 fog = through_fog(local, behind, grain);
		// Seen along the ground from afar a bank is too flat for the few steps through it: it melts into the air.
		float far_off = smoothstep(0.45, 0.95, fog.z / (10000.0 + 30.0 * eye));
		float clear = mix(1.0, mix(fog.x, 1.0, far_off), strength);
		float toward = max(dot(ray, world_sun_direction), 0.0);
		vec3 lit = (sky_color * 0.85 + fog_sun * (0.12 + 0.35 * pow(toward, 6.0) * (1.0 - 0.8 * in_fog))) * (1.0 + 0.35 * fog.y);
		// Lit from all of the sky at once: paler than the part of it toward a low sun.
		lit = mix(lit, vec3(dot(lit, vec3(0.3, 0.59, 0.11))), 0.5);
		// Far away it is in the air's haze like everything else.
		vec4 air = world_haze_at(world_view.xyz + ray * fog.z);
		color = mix(mix(lit * light_at(up_at(world_view.xyz)), air.rgb, air.a), color, clear);
		stay *= clear;
	}
	if (flat_clouds > 0.0 && behind > eye * 0.5) {
		vec4 above = clouds_from_space(ray);
		color = mix(color, above.rgb, above.a);
		stay *= 1.0 - above.a;
	}
	float alpha = max(1.0 - stay, color.r + color.g + color.b > 0.0001 ? 0.02 : 0.0);
	if (alpha < 0.002) {
		discard;
	}
	ALBEDO = color / alpha;
	ALPHA = alpha;
}
