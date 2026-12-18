// How the world looks around the planet and through its air. Ground, sea, plants, clouds and sky
// all use this, so they bend and fade together. WorldView sets the globals every frame.
//
// Tiles and plants are placed on a flat plane (metres from the scene's origin) and bent here the
// way src/core/common/planet.h does it: the origin's sea level stays where it is, +y up, and
// everything else curves away from it.

global uniform vec4 world_view;          // camera position in the scene, w = its altitude
global uniform vec4 world_place;         // the same on the flat plane: x, height above the ground, z, 1 = inside the ground
global uniform vec4 world_haze;          // air per metre at the sea, height it thins out over, clearness, under water 0 or 1
global uniform vec3 world_horizon_color; // linear
global uniform vec3 world_zenith_color;
global uniform vec3 world_sun_direction; // toward the sun or moon
global uniform vec3 world_sun_glow;
global uniform vec3 world_water_color;
// The world's clock in seconds (stands still with the world, starts over after an hour), how
// stormy the sea is 0..1, how strongly the sun or moon casts shadows 0..1, how bright direct light
// is next to the sky's 0..1 (LightingRig.direct_light: little by moonlight).
global uniform vec4 world_state;

const float PLANET_RADIUS = 6366197.72;
const float AIR_HEIGHT = 8000.0;         // the sky thins out over this many metres
const vec3 SEA_DEEP = vec3(0.0055, 0.024, 0.042);
const vec3 SEA_SHALLOW = vec3(0.0246, 0.107, 0.107);

// sin(a) / a, exact enough for small angles where sin() on a graphics card isn't.
float sinc(float a) {
	float s = a * a;
	return a < 0.8 ? 1.0 - s / 6.0 * (1.0 - s / 20.0 * (1.0 - s / 42.0)) : sin(a) / a;
}

// Flat place and altitude -> position in the scene.
vec3 bend(vec2 flat_at, float altitude) {
	float angle = length(flat_at) / PLANET_RADIUS;
	float half_sine = 0.5 * angle * sinc(0.5 * angle);
	vec2 along = flat_at * ((1.0 + altitude / PLANET_RADIUS) * sinc(angle));
	return vec3(along.x, altitude - (PLANET_RADIUS + altitude) * 2.0 * half_sine * half_sine, along.y);
}

vec3 up_at(vec3 position) {
	return normalize(position + vec3(0.0, PLANET_RADIUS, 0.0));
}

float altitude_at(vec3 position) {
	float flat_squared = dot(position.xz, position.xz);
	float from_centre = PLANET_RADIUS + position.y;
	return (position.y * (2.0 * PLANET_RADIUS + position.y) + flat_squared) / (sqrt(flat_squared + from_centre * from_centre) + PLANET_RADIUS);
}

// Distance that decides the level of detail (terrain_streamer.h). Flying high counts as far.
float detail_distance(vec2 flat_at) {
	return length(vec2(distance(flat_at, world_place.xz), world_place.y));
}

// How much brighter or darker it is where `up` is up than where the camera is. Only matters
// for places hundreds of kilometres away: from space one side of the planet is dark.
float light_at(vec3 up) {
	float there = smoothstep(-0.12, 0.25, dot(up, world_sun_direction));
	float here = smoothstep(-0.12, 0.25, dot(up_at(world_view.xyz), world_sun_direction));
	return min((there + 0.01) / (here + 0.01), 2.0);
}

// Share of the air's own light on the way between two altitudes, `distance_` metres.
float air_between(float from, float to, float distance_) {
	float lowest = max(min(from, to), 0.0);
	float rise = abs(from - to) / world_haze.y;
	float average = rise < 0.01 ? 1.0 - 0.5 * rise : (1.0 - exp(-rise)) / rise;
	return world_haze.x * exp(-lowest / world_haze.y) * average * distance_;
}

// The sky without sun, stars and clouds; `air` = how much of it there is (space is black).
// Below the horizon it stays the horizon's colour.
vec3 sky_light(vec3 direction, vec3 horizon, vec3 zenith, vec3 sun, vec3 glow, out float air) {
	float eye = max(world_view.w, 0.0);
	vec3 up = up_at(world_view.xyz);
	float from_centre = PLANET_RADIUS + eye;
	float sine = dot(direction, up);
	float dip = sqrt(eye * (2.0 * PLANET_RADIUS + eye)) / from_centre;   // of the horizon
	float rise = max(sine + dip, 0.0);
	vec3 color = mix(zenith, horizon, exp(-rise * 4.5));
	float toward_sun = max(dot(direction, sun), 0.0);
	color += glow * (0.35 * pow(toward_sun, 6.0) + 0.5 * pow(toward_sun, 40.0)) * exp(-rise * 2.0);
	float lowest = sine >= 0.0 ? eye : max(from_centre * sqrt(max(1.0 - sine * sine, 0.0)) - PLANET_RADIUS, 0.0);
	air = 1.0 - exp(-exp(-lowest / AIR_HEIGHT) * mix(40.0, 4.0, smoothstep(0.0, 0.5, sine)));
	// Where the view passes closest to the ground it may be another time of day.
	color *= light_at(up_at(world_view.xyz + direction * max(-sine * from_centre, 0.0)));
	// Fog and storms hide the sky, most of all near the horizon. High up you are above them.
	float murk = (1.0 - world_haze.z) * exp(-eye / 4000.0);
	return mix(color, horizon, murk * exp(-rise * mix(14.0, 0.7, murk)));
}

// Beams of sunlight in the water, fanning out from where the sun is.
float sun_shafts(vec3 ray) {
	vec3 sun = normalize(vec3(world_sun_direction.x * 0.7, max(world_sun_direction.y, 0.2), world_sun_direction.z * 0.7));   // bent by the surface
	vec3 side = normalize(cross(sun, vec3(0.31, 0.2, 0.93)));
	float toward = dot(ray, sun);
	float around = atan(dot(ray, side), dot(ray, cross(sun, side)));
	float t = world_state.x * 0.0017453293;   // one turn in an hour
	float beams = sin(around * 7.0 + t * 90.0) + sin(around * 17.0 - t * 140.0) + sin(around * 31.0 + t * 190.0);
	float strength = smoothstep(-0.5, 1.0, toward) * (1.0 - smoothstep(0.97, 1.0, toward) * 0.5);
	return smoothstep(0.2, 2.2, beams) * strength * exp(min(world_view.w, 0.0) * 0.045) * world_state.w * 1.6;
}

// Colour and strength of the air between the camera and a position in the scene, for FOG.
vec4 world_haze_at(vec3 position) {
	vec3 to = position - world_view.xyz;
	float far = length(to);
	if (world_haze.w > 0.5) {
		vec3 ray = to / max(far, 0.001);
		return vec4(world_water_color * (1.0 + sun_shafts(ray) * (1.0 - exp(-far * 0.06))), 1.0 - exp(-far * world_haze.x));
	}
	// In two halves: a long way passes through higher or lower air in the middle.
	float middle = altitude_at(world_view.xyz + to * 0.5);
	float there = altitude_at(position);
	float depth = air_between(world_view.w, middle, far * 0.5) + air_between(middle, there, far * 0.5);
	float amount = 1.0 - exp(-depth);
	vec3 direction = to / max(far, 0.001);
	float toward_sun = max(dot(direction, world_sun_direction), 0.0);
	vec3 color = mix(world_zenith_color, world_horizon_color, mix(0.45, 1.0, max(amount, 1.0 - world_haze.z)));
	color += world_sun_glow * (0.35 * pow(toward_sun, 6.0) + 0.5 * pow(toward_sun, 40.0)) * amount;
	return vec4(color * light_at(up_at(position)), amount);
}

// Open water from far away, all in: its own colour, the sky and the sun in it. `flat_at`: broad
// patches of wind on it, so it isn't one even sheet.
vec3 sea_light(vec3 to_eye, vec3 up, vec2 flat_at) {
	float facing = clamp(dot(to_eye, up), 0.0, 1.0);
	vec2 p = flat_at * (6.2831853 / 4096.0);
	p += 0.8 * vec2(sin(p.y * 2.0 + p.x), sin(p.x * 3.0 - p.y));
	float patches = sin(p.x * 3.0 + p.y * 2.0) * sin(p.y * 4.0 - p.x);
	float mirror = 0.02 + (0.66 + 0.07 * patches) * pow(1.0 - facing, 4.0);   // waves keep it from being a full mirror
	float daylight = clamp(dot(world_horizon_color, vec3(0.5)), 0.02, 1.0);
	vec3 sky = mix(world_horizon_color, world_zenith_color, clamp(facing * 1.5, 0.0, 1.0));
	float glint = pow(max(dot(normalize(to_eye + world_sun_direction), up), 0.0), 220.0);
	vec3 color = mix(SEA_DEEP * (1.15 + 0.2 * patches) * daylight, sky, mirror) + world_sun_glow * 2.0 * glint;
	return color * light_at(up);
}
