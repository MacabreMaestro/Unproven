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
// The same by day, which is what the air looks like from space wherever the sun is up.
global uniform vec3 world_day_horizon;
global uniform vec3 world_day_zenith;
global uniform vec3 world_sun_direction; // toward the sun or moon
global uniform vec3 world_sun;           // toward the sun itself
global uniform vec3 world_sun_glow;
global uniform vec3 world_water_color;
// The world's clock in seconds (stands still with the world, starts over after an hour), how
// stormy the sea is 0..1, how strongly the sun or moon casts shadows 0..1, how bright direct light
// is next to the sky's 0..1 (LightingRig.direct_light: little by moonlight).
global uniform vec4 world_state;
// Settings.QUALITY_TIERS: 0 low .. 3 ultra. What each shader leaves out on the lower ones is
// noted where it does.
global uniform float world_quality;

const float PLANET_RADIUS = 6366197.72;
const float AIR_HEIGHT = 8000.0;         // the sky thins out over this many metres
const float AIR_TOP = 60000.0;           // above this there is next to none
const float EARTH_HAZE = 0.7;            // how many times as hazy again it is, seen from space
// The sea has no mirror in it: waves and depth make it one opaque blue, greyer in the cold, clearer
// and bluer in warm parts (world_warmth, 0..1 where the camera is).
global uniform float world_warmth;
// The season where the camera is (Forests): x fresh spring green, y autumn, z winter (leaves
// fallen), 0..1 each; all 0 near the equator.
global uniform vec4 world_season;
// The air around the camera (UnpWeather.air_picture: fog, its top, wind x and z in m/s) and where
// the camera is in it: x, y, its width in metres, w = 1 once there is one (CloudLayer).
global uniform vec4 world_air_place;
// Grass through the year: fresh in spring, turning gold and brown in autumn, dull and faded in winter.
vec3 grass_in_season(vec3 color, float chance) {
	vec3 faded = vec3(dot(color, vec3(0.35, 0.5, 0.15))) * vec3(1.18, 1.05, 0.78);
	color *= 1.0 + 0.12 * world_season.x * vec3(0.9, 1.1, 0.7);
	color = mix(color, faded * vec3(1.15, 1.0, 0.7), world_season.y * (0.3 + 0.2 * chance));
	return mix(color, faded * 0.85, world_season.z * 0.55);
}
// Metres the camera is under the surface of the sea, a lake or a river; 0 above it.
global uniform float world_under;
// Seconds since the engine started, whatever the world's clock does (WorldView).
global uniform float world_ticks;
vec3 sea_deep() {
	return mix(vec3(0.016, 0.052, 0.075), vec3(0.006, 0.075, 0.135), world_warmth);
}
vec3 sea_shallow() {
	return mix(vec3(0.03, 0.11, 0.115), vec3(0.03, 0.26, 0.27), world_warmth);
}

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

// One light for everything near the camera: ground, stones, people, vehicles, ice. The sun, the moon and
// lamps are the engine's own light, the same for all (no shader here has a light() of its own), and
// of the sky's light, which comes from above, a face gets this share (AO): all of it looking up, less
// the further it looks down.
float sky_share(vec3 facing, vec3 up) {
	return 0.5 + 0.5 * pow(0.5 + 0.5 * clamp(dot(facing, up), -1.0, 1.0), 1.5);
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

// The same for the sea: by the camera's height above the sea, not above the ground (over deep
// water the floor is far down), as UnpTerrainView lays out the sea's squares.
float sea_detail_distance(vec2 flat_at) {
	return length(vec2(distance(flat_at, world_place.xz), abs(world_view.w)));
}

// 0..1: how far the camera is out of the air. LightingRig.SPACE_FROM, SPACE_TO.
float in_space() {
	return smoothstep(40000.0, 200000.0, world_view.w);
}

// From far out the planet is drawn this much nearer and smaller, which looks the same: the depth
// buffer can't tell distances of many thousand kilometres apart. WorldView.SHRINK_FROM.
float space_shrink() {
	return min(1.0, 300000.0 / max(world_view.w, 1.0));
}

// From the ground up to the air's top the endless map is drawn; from space the globe: the map once
// round the whole planet, as the map editor shows it. Between them the air thickens to a veil under
// which the one fades out and the other in (WorldView._grow_map). Neither moves or changes size: the
// globe lies where the planet is, as large as it is, with the place under the camera on top.
// Everything still goes over the endless flat map, bent round a planet the Earth's size.
// x: how much of the map is seen, y: unused (1), z: how much of the globe, w: the veil 0..1.
global uniform vec4 world_globe;
global uniform mat3 world_globe_turn;   // from the camera's place (x along the map, y up, z down it) to the globe

// How much of a picture is the globe's, of the map's and the globe's together.
float globe_share() {
	return world_globe.z / max(world_globe.x + world_globe.z, 1e-4);
}

// Peirce's projection, as worldgen/net.cpp: the lemniscate sine and its slope.
float lemniscate_sine(float x, out float slope) {
	const float SIDE = 2.62205755;
	float value = 0.0;
	slope = 0.0;
	float weight[6] = float[](0.955005987, -0.0430494956, 0.00186048723, -8.03989552e-5, 3.47435388e-6, -1.50140445e-7);
	for (int n = 0; n < 6; n++) {
		float k = float(2 * n + 1) * 3.14159265 / SIDE;
		value += weight[n] * sin(k * x);
		slope += weight[n] * k * cos(k * x);
	}
	return value;
}

// A place on the map's square (-0.5..0.5 across, and on beyond it) -> direction on the globe, +y north.
vec3 net_direction(vec2 uv) {
	const float SIDE = 2.62205755;
	float d1, d2;
	float s1 = lemniscate_sine(uv.x * SIDE, d1);
	float s2 = lemniscate_sine(uv.y * SIDE, d2);
	float a = s1 * d2;
	float b = s2 * d1;
	float d = 1.0 - s1 * s1 * s2 * s2;
	float n = max(d * d + a * a + b * b, 1e-12);
	return vec3(2.0 * a * d, d * d - a * a - b * b, 2.0 * b * d) / n;
}

// Where on the globe a place is seen that lies `angle` radians round the planet from the one under
// the camera, toward `bearing` (x, z along the map).
vec3 globe_direction(vec2 bearing, float angle) {
	return normalize(world_globe_turn * vec3(bearing.x * sin(angle), cos(angle), bearing.y * sin(angle)));
}

// A picture of the globe (longitude across, north on top, as UnpWorldMap.to_image) at a direction;
// `spread`: radians a pixel covers there.
vec4 globe_picture_at(sampler2D picture, vec3 direction, float spread) {
	vec2 uv = vec2(atan(-direction.z, direction.x) / 6.2831853 + 0.5, 0.5 - asin(clamp(direction.y, -1.0, 1.0)) / 3.14159265);
	return textureLod(picture, uv, log2(max(spread * float(textureSize(picture, 0).x) / 6.2831853, 1.0)));
}

// From high up mountains sink to nubs and then to a flat map of colours.
float seen_height(float height) {
	return height * (1.0 - 0.94 * smoothstep(50000.0, 130000.0, world_view.w));
}

// How much brighter or darker it is where `up` is up than where the camera is. Only matters
// for places hundreds of kilometres away: from space one side of the planet is dark, and the
// colours are those of the day (LightingRig), whatever time it is below the camera.
float light_there(vec3 up) {
	return smoothstep(-0.12, 0.25, dot(up, world_sun));   // daylight there, from the sun itself
}
float light_here_to_there(vec3 up) {
	float here = light_there(up_at(world_view.xyz));
	return min((light_there(up) + 0.01) / (here + 0.01), 2.0);
}
float light_at(vec3 up) {
	return mix(light_here_to_there(up), light_there(up) + 0.004, in_space());
}

// The colour of a cloudless sky low down: of this time of day near the camera, of the day from space.
vec3 day_or_now(vec3 now, vec3 by_day) {
	return mix(now, by_day, in_space());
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

// What is seen with the camera inside the ground (photo mode): earth, a few metres in.
const vec3 INSIDE_GROUND_COLOR = vec3(0.05, 0.04, 0.032);

// Smooth noise 0..1 on a grid of `cells` (a whole number) across ORIGIN_STEP (4096 m), so it
// repeats where the scene's moves do and never shows a seam.
float wrapped_hash(ivec2 c) {
	uint h = uint(c.x) * 1664525u ^ uint(c.y) * 1013904223u;
	h ^= h >> 16u;
	h *= 0x7feb352du;
	h ^= h >> 15u;
	h *= 0x846ca68bu;
	h ^= h >> 16u;
	return float(h) / 4294967295.0;
}

float wrapped_noise(vec2 at, float cells) {
	vec2 p = at * (cells / 4096.0);
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	ivec2 c = ivec2(mod(i, cells));
	ivec2 d = ivec2(mod(i + 1.0, cells));
	return mix(mix(wrapped_hash(c), wrapped_hash(ivec2(d.x, c.y)), f.x),
			mix(wrapped_hash(ivec2(c.x, d.y)), wrapped_hash(d), f.x), f.y);
}

// Speeds that bring a pattern back where it was after the sea's clock (3600 s) goes round:
// a whole number of 4096 m.
const float SEA_DRIFT = 4096.0 / 3600.0;   // m/s

// Where the waves overhead gather the sunlight into the water: bright patches on the surface that
// drift, merge and break up as the waves cross. Godrays are as bright as them (sun_shafts),
// the light on the sea floor is it again, finer (terrain.gdshader: caustics). `at`: flat place
// on the surface, as world_place.
float sea_light_patches(vec2 at) {
	float t = world_state.x;
	float a = wrapped_noise(at + vec2(2.0, 1.0) * SEA_DRIFT * t, 1365.0);   // 3 m
	float b = wrapped_noise(vec2(at.x * 0.8 - at.y * 0.6, at.x * 0.6 + at.y * 0.8) + vec2(-1.0, 2.0) * SEA_DRIFT * t, 745.0);   // 5.5 m
	float c = wrapped_noise(at + vec2(0.0, -1.0) * SEA_DRIFT * t, 256.0);   // 16 m: clumps and clear stretches
	return smoothstep(0.4, 0.75, a * 0.55 + b * 0.45 + (c - 0.5) * 0.5);
}

// Where the beams under water come from: exactly where the sun is seen through the surface (which
// isn't drawn bent), so they meet in it. A low sun's come from a little above the horizon.
vec3 sun_in_water() {
	return normalize(vec3(world_sun_direction.x, max(world_sun_direction.y, 0.2), world_sun_direction.z));
}

// Beams of sunlight in the water, fanning out from where the sun is. They all point at the sun,
// so where they meet stays put whichever way you swim, as it does in real water; but each beam is
// as bright as the patch of light the waves gather overhead where it comes down near you
// (sea_light_patches), so they sway, brighten and die away as the waves go over, and swimming
// across them slides them past.
float sun_shafts(vec3 ray) {
	if (world_quality < 0.5) {   // low: no beams
		return 0.0;
	}
	vec3 sun = sun_in_water();
	vec3 side = normalize(cross(sun, vec3(0.31, 0.2, 0.93)));
	vec3 other = cross(sun, side);
	float toward = dot(ray, sun);
	float around = atan(dot(ray, side), dot(ray, other));
	vec2 way = vec2(cos(around), sin(around));
	float t = world_state.x * 0.0017453293;   // one turn in an hour
	// Few, broad and soft: a handful of wide beams that drift and merge, not a comb.
	float beams = sin(around * 3.0 + t * 60.0) + 0.7 * sin(around * 5.0 - t * 85.0) + 0.4 * sin(around * 8.0 + t * 110.0);
	float deep = world_under;
	vec2 comes_down = world_place.xz + sun.xz * (deep / sun.y) + vec2(dot(side, vec3(1.0, 0.0, 0.0)), dot(side, vec3(0.0, 0.0, 1.0))) * way.x * 5.0
			+ vec2(dot(other, vec3(1.0, 0.0, 0.0)), dot(other, vec3(0.0, 0.0, 1.0))) * way.y * 5.0;
	// Only the broad clumps (16 m): finer patches would flicker from beam to beam like a comb.
	float gathered = smoothstep(0.3, 0.7, wrapped_noise(comes_down * 0.4 + vec2(0.0, -1.0) * SEA_DRIFT * world_state.x, 256.0));
	float strength = smoothstep(-0.5, 1.0, toward) * (1.0 - smoothstep(0.97, 1.0, toward) * 0.5);
	float soft = 0.12 + 1.1 * smoothstep(-1.0, 1.9, beams);
	// Clouds over the sun take them away (world_state.z: how strongly the sun casts shadows now).
	return soft * mix(0.4, 1.3, gathered) * strength * exp(-world_under * 0.045) * world_state.w * world_state.z * 0.9;
}

// The light of the water all round, seen under water along `ray`: brighter looking up, toward
// the surface, the more so the nearer it is; darker looking down. So one can tell which way is up
// and roughly how deep one is (world_water_color itself darkens with depth: WorldView).
vec3 water_light(vec3 ray) {
	float toward = dot(ray, up_at(world_view.xyz));
	float near = exp(-world_under * 0.04);
	return world_water_color * mix(0.55, 1.0 + 1.8 * near, smoothstep(-0.5, 1.0, toward));
}

// Trees, plants and stones carry two things in INSTANCE_CUSTOM.w (src/gdext/nodes/fade_in.h): how damp it is
// where they stand, 0..1 ...
float item_damp(float both) {
	return fract(both) * (32.0 / 31.0);
}
// ... and when they were put there: how much of them has faded in, 0..1, over half a second.
float item_shown(float both) {
	return smoothstep(0.0, 0.5, world_ticks - floor(both) / 16.0);
}

// 0..1 in a fine, even pattern on screen, for fading without blending.
float screen_pattern(vec2 pixel) {
	return fract(52.9829189 * fract(dot(floor(pixel), vec2(0.06711056, 0.00583715))));
}

// Colour and strength of the air between the camera and a position in the scene, for FOG.
vec4 world_haze_at(vec3 position) {
	vec3 to = position - world_view.xyz;
	float far = length(to);
	if (world_place.w > 0.5) {   // the camera is inside the ground (photo mode): earth all round
		return vec4(INSIDE_GROUND_COLOR, 1.0 - exp(-far * 0.4));
	}
	if (world_haze.w > 0.5) {
		vec3 ray = to / max(far, 0.001);
		return vec4(water_light(ray) * (1.0 + sun_shafts(ray) * (1.0 - exp(-far * 0.06))), 1.0 - exp(-far * world_haze.x));
	}
	vec3 direction = to / max(far, 0.001);
	// From above the air: only the way through it counts.
	vec3 start = world_view.xyz;
	float seen_from = world_view.w;
	if (seen_from > AIR_TOP) {
		float sine = dot(direction, up_at(start)) * (PLANET_RADIUS + seen_from);
		float square = sine * sine - (seen_from - AIR_TOP) * (2.0 * PLANET_RADIUS + seen_from + AIR_TOP);
		if (sine < 0.0 && square > 0.0) {
			float before = min(-sine - sqrt(square), far);
			start += direction * before;
			far -= before;
			seen_from = AIR_TOP;
		}
	}
	// In two halves: a long way passes through higher or lower air in the middle.
	float middle = altitude_at(start + direction * far * 0.5);
	float there = altitude_at(position);
	float depth = air_between(seen_from, middle, far * 0.5) + air_between(middle, there, far * 0.5);
	// The higher up, the more of the day's light the air below throws back: the land turns paler.
	depth *= 1.0 + EARTH_HAZE * smoothstep(8000.0, 400000.0, world_view.w);
	// And from high up the veil between the map and the globe (world_globe.w).
	float amount = 1.0 - exp(-depth) * (1.0 - world_globe.w);
	float toward_sun = max(dot(direction, world_sun_direction), 0.0);
	float low = mix(0.45, 1.0, max(amount, 1.0 - world_haze.z));
	vec3 color = mix(world_zenith_color, world_horizon_color, low);
	// The air is lit: warmer and brighter toward the sun, cooler and bluer away from it, so hills
	// one behind the other stand apart in layers of colour.
	vec3 tint = mix(vec3(0.9, 0.96, 1.1), vec3(1.06, 1.02, 0.95), smoothstep(-0.4, 0.8, dot(direction, world_sun_direction))) * world_haze.z
			+ (1.0 - world_haze.z);
	color *= tint;
	color += world_sun_glow * (0.6 * pow(toward_sun, 3.0) + 0.35 * pow(toward_sun, 6.0) + 0.5 * pow(toward_sun, 40.0)) * amount;
	// From space: the air as it is by day, wherever the sun is up there.
	vec3 up = up_at(position);
	vec3 by_day = mix(world_day_zenith, world_day_horizon, low) * tint * (light_there(up) + 0.004);
	return vec4(mix(color * light_here_to_there(up), by_day, in_space()), amount);
}

// Open water from far away, all in. `flat_at`: broad patches of wind on it, so it isn't one even
// sheet.
// How rough the sea is there by the wind (Weather.Conditions.sea()), for what is too far off for
// its waves to be drawn: the whitecaps seen from afar. Near the camera it is world_state.y. `air`:
// the picture of the wind around (CloudLayer, through MaterialLibrary.set_sea_air), placed by
// world_air_place. (Handed to the sea's materials, not a global: a global texture that changes
// sets every material up again, two long frames each time.)
float sea_roughness_at(sampler2D air, vec2 flat_at) {
	if (world_air_place.w < 0.5) {
		return world_state.y;
	}
	vec2 wind = textureLod(air, world_air_place.xy + (flat_at - world_view.xz) / world_air_place.z, 0.0).ba;
	return clamp(length(wind) / 26.0, 0.0, 1.0);
}

// Which way the wind blows there along the flat plane (x, z), a unit vector: the whitecaps seen
// from afar lie along it. Along x where nothing is known.
vec2 sea_wind_way(sampler2D air, vec2 flat_at) {
	if (world_air_place.w < 0.5) {
		return vec2(1.0, 0.0);
	}
	vec2 wind = textureLod(air, world_air_place.xy + (flat_at - world_view.xz) / world_air_place.z, 0.0).ba;
	return dot(wind, wind) > 1e-4 ? normalize(wind) : vec2(1.0, 0.0);
}

// Whitecaps as seen from afar, 0..1: short streaks of white along the crests, across the way the
// wind blows (`way`, sea_wind_way), that appear and die away where they are, as many as the wind
// makes, none in a light breeze. `pixel`: metres a pixel covers; where it covers more than a
// streak they blend into a slightly paler sea.
float sea_specks(vec2 flat_at, float pixel, float rough, vec2 way) {
	float share = smoothstep(0.15, 0.45, rough) * mix(0.004, 0.05, rough * sqrt(rough));   // of the surface
	if (share <= 0.0) {
		return 0.0;
	}
	const float SIDE = 8.0;   // m: at most one fleck in each square, 512 across 4096 m
	vec2 p = flat_at / SIDE;
	vec2 i = floor(p);
	ivec2 c = ivec2(mod(i, 512.0));
	vec2 centre = 0.35 + 0.3 * vec2(wrapped_hash(c), wrapped_hash(c + ivec2(1031, 0)));   // room for a streak
	float radius = mix(0.6, 1.3, rough);
	// A fleck lives a share of its 6 s round (600 rounds in the sea's hour), the more the windier.
	float lives = clamp(share * SIDE * SIDE / (3.1416 * radius * radius), 0.0, 1.0);
	float life = fract(world_state.x / 6.0 + wrapped_hash(c + ivec2(0, 2053)));
	float strength = life < lives ? sin(3.1416 * life / lives) : 0.0;
	// A crest runs across the wind: the streak is three times as long that way as it is wide,
	// and as long as the square leaves room for.
	vec2 off = (p - i - centre) * SIDE;
	vec2 streak = vec2(dot(off, way), dot(off, vec2(-way.y, way.x)));
	float d = length(streak * vec2(1.0, max(0.33, radius / 2.7))) / (radius * (0.6 + 0.4 * strength));
	float fleck = (1.0 - smoothstep(0.5, 1.0, d)) * strength;
	return mix(fleck * 0.9, share * 0.7, smoothstep(radius * 0.5, radius * 3.0, pixel)) * (1.0 - in_space());
}

// Open water from far away: one even colour.
vec3 sea_light(vec3 up, vec2 flat_at) {
	float daylight = clamp(dot(day_or_now(world_horizon_color, world_day_horizon), vec3(0.5)), 0.006, 1.0);
	return sea_deep() * daylight * light_at(up);
}

// Foam on the sea, lit as the sea is.
vec3 sea_foam(vec3 up) {
	float daylight = clamp(dot(day_or_now(world_horizon_color, world_day_horizon), vec3(0.5)), 0.006, 1.0);
	return vec3(0.8, 0.85, 0.87) * daylight * 1.1 * light_at(up);
}

// Open water too far off for its waves, as it is seen: the even colour, the sky mirrored in it at
// a flat angle (grey in a storm) and the flecks of white; the sun's glitter comes on top (sea_far_glint).
// `eye`: from the surface to the camera. `patches` (sea_cap_patches, 0 for none): the flecks gather where they are high.
vec3 sea_far(vec3 up, vec3 eye, vec2 flat_at, float pixel, float rough, float patches, vec2 way) {
	float facing = clamp(dot(up, eye), 0.0, 1.0);
	float mirror = (0.03 + 0.55 * pow(1.0 - facing, 5.0)) * (1.0 - in_space());
	vec3 sky = mix(world_horizon_color, world_zenith_color, 0.3);
	sky = mix(sky, world_horizon_color * vec3(0.72, 0.74, 0.76), smoothstep(0.2, 0.9, rough) * 0.6);
	vec3 water = mix(sea_light(up, flat_at), sky, mirror);
	float specks = sea_specks(flat_at, pixel, rough, way) * clamp(1.0 + 1.8 * patches, 0.15, 1.8);
	return mix(water, sea_foam(up), min(specks, 1.0));
}

// How much of the sun's glitter is seen there on such water.
float sea_far_glint(vec3 up, vec3 eye, float rough) {
	// The sun (or moon) in it: the waves' slopes, too small to see from here, each turn it toward
	// the eye somewhere near where a mirror would, so it lies as a path of glitter, narrow on calm
	// water and wide on rough.
	vec3 mirrored_sun = reflect(-eye, up);
	float spread = mix(0.02, 0.12, sqrt(clamp(rough, 0.0, 1.0)));
	float off = 1.0 - max(dot(mirrored_sun, world_sun_direction), 0.0);   // about half the angle squared
	float glint = exp(-2.0 * off / (spread * spread)) * mix(3.0, 1.1, sqrt(clamp(rough, 0.0, 1.0)));
	return glint * (1.0 - in_space());
}

