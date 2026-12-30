shader_type sky;
// Outdoor sky: the same light the air takes on with distance, with sun, moon and stars. Higher up
// it gets darker, and in space it is black. LightingRig sets everything from the time of day and
// the weather. Clouds are drawn separately (clouds.gdshader).

#include "res://assets/shaders/world_common.gdshaderinc"

uniform vec3 horizon_color = vec3(0.4);
uniform vec3 zenith_color = vec3(0.1, 0.2, 0.5);
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
// The moon moves every frame (LightingRig._update_stars): a global, so the sky's light isn't
// worked out again each time.
global uniform vec3 world_moon_direction;
global uniform float world_sun_seen;   // 0..1: 0 behind a cloud or in fog (LightingRig.sun_seen)
uniform sampler2D moon_surface : source_color, filter_linear_mipmap, repeat_disable;   // MoonSurface
uniform vec3 glow = vec3(0.0);
uniform vec3 disc_color = vec3(6.0);
uniform float stars : hint_range(0.0, 1.0) = 0.0;

const float MOON_SIZE = 0.0175;   // radians across the middle of its disc

// The stars (StarCatalog): Earth's sky, turned by world_star_turn (from the celestial sphere to the
// scene; once round a day, about the same pole as the sun). Set every frame as globals, so the
// sky's own uniforms (which make Godot redraw its light) stay as they are.
global uniform mat3 world_star_turn;
global uniform mat3 world_view_axes;   // the camera's right, up and back, in the scene
global uniform vec4 world_stars;       // radians a pixel spans, seconds for the flicker, constellation lines 0..1
uniform sampler2D star_map : filter_nearest, repeat_disable;
uniform sampler2D line_map : filter_linear, repeat_enable;
uniform vec4 polar_stars[8];         // stars near the celestial poles: direction, brightness
uniform float polar_colors[8];
uniform int polar_count = 0;
const vec2 STAR_MAP = vec2(1024.0, 512.0);   // StarCatalog.MAP_SIZE
const float FAINTEST = 6.8;                  // StarCatalog.FAINTEST
const vec3 GALACTIC_POLE = vec3(-0.8677, -0.1981, 0.456);     // in celestial directions
const vec3 GALACTIC_CENTRE = vec3(-0.0549, -0.8734, -0.4838);

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

// Colour of a star from its B-V colour index (as StarCatalog.color_index stores it).
vec3 star_color(float index) {
	float bv = index * 2.4 - 0.4;
	vec3 c = mix(vec3(0.66, 0.76, 1.0), vec3(1.0, 0.98, 0.95), smoothstep(-0.3, 0.3, bv));
	c = mix(c, vec3(1.0, 0.87, 0.66), smoothstep(0.3, 0.9, bv));
	c = mix(c, vec3(1.0, 0.68, 0.43), smoothstep(0.9, 1.4, bv));
	return mix(c, vec3(1.0, 0.5, 0.34), smoothstep(1.4, 1.9, bv));
}

// One star: a point a pixel or two across, the brightest with a faint sparkle of four rays, and
// all of them flickering ever so slightly (more near the horizon, through more air).
vec3 one_star(vec3 at, vec3 c, float b, float index, float low, vec3 right, vec3 up) {
	float magnitude = FAINTEST - b * (FAINTEST + 1.5);
	float light = 2.5 * pow(10.0, -0.24 * (magnitude - 1.0));   // brightness as the eye takes it
	vec3 off = at - c;
	float pixel = world_stars.x;
	float size = pixel * mix(0.8, 2.0, b);
	float core = exp(-dot(off, off) / (size * size));
	float x = dot(off, right) / pixel;
	float y = dot(off, up) / pixel;
	float rays = smoothstep(0.7, 1.0, b) * (exp(-y * y * 3.0 - abs(x) * 0.5 / b) + exp(-x * x * 3.0 - abs(y) * 0.5 / b)) * 0.18;
	float seed = fract(at.x * 91.7 + at.y * 37.3 + at.z * 13.1);
	float t = world_stars.y;
	float flicker = 1.0 + (0.08 + 0.3 * low) * sin(t * (2.1 + 3.7 * seed) + seed * 61.0) * sin(t * (0.7 + 1.3 * fract(seed * 7.3)) + seed * 17.0);
	return star_color(index) * light * (core + rays) * flicker;
}

float sky_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

// Stars, the Milky Way and (when stared at for a while) the constellation lines, in the direction
// `dir`, over a sky of colour `sky`. The brighter the sky, the fewer stars show: at dusk the
// brightest first, all of them only in a dark sky.
vec3 night_sky(vec3 dir, vec3 sky, float shown) {
	mat3 to_stars = transpose(world_star_turn);
	vec3 c = to_stars * dir;
	vec3 right = to_stars * world_view_axes[0];
	vec3 up_view = to_stars * world_view_axes[1];
	float rise = dot(dir, up_at(world_view.xyz));
	float low = 1.0 - smoothstep(0.0, 0.35, rise);
	vec3 light = vec3(0.0);
	float dec = asin(clamp(c.z, -1.0, 1.0));
	vec2 place = vec2(fract(atan(c.y, c.x) / 6.2831853), dec / 3.1415927 + 0.5);
	ivec2 cell = ivec2(floor(place * STAR_MAP));
	int reach = abs(dec) > 1.05 ? 3 : 1;   // cells are narrow toward the poles
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -reach; dx <= reach; dx++) {
			ivec2 at = ivec2((cell.x + dx + int(STAR_MAP.x)) % int(STAR_MAP.x), clamp(cell.y + dy, 0, int(STAR_MAP.y) - 1));
			vec4 star = texelFetch(star_map, at, 0);
			if (star.b > 0.0) {
				float ra = (float(at.x) + star.r) / STAR_MAP.x * 6.2831853;
				float sd = ((float(at.y) + star.g) / STAR_MAP.y - 0.5) * 3.1415927;
				light += one_star(vec3(cos(sd) * cos(ra), cos(sd) * sin(ra), sin(sd)), c, star.b, star.a, low, right, up_view);
			}
		}
	}
	for (int i = 0; i < polar_count; i++) {
		light += one_star(polar_stars[i].xyz, c, polar_stars[i].w, polar_colors[i], low, right, up_view);
	}
	// The Milky Way: a faint band of uneven light, brightest toward the middle of the galaxy.
	float band = exp(-pow(dot(c, GALACTIC_POLE) / 0.2, 2.0));
	if (band > 0.01 && world_quality > 0.5) {   // low quality: no Milky Way
		float clouds = sky_noise(c * 9.0) * 0.65 + sky_noise(c * 23.0) * 0.35;
		band *= smoothstep(0.25, 0.8, clouds) * (1.0 + 2.0 * pow(max(dot(c, GALACTIC_CENTRE), 0.0), 3.0));
		light += vec3(0.62, 0.66, 0.8) * band * 0.05;
	}
	light *= mix(0.25, 1.0, smoothstep(0.0, 0.2, rise));   // through more air low down
	float sky_light = dot(sky, vec3(0.3, 0.59, 0.11));
	light = max(light - vec3(sky_light * 1.2), vec3(0.0));
	// Constellation lines, very faint, after staring at the sky for a while (LightingRig).
	if (world_stars.z > 0.001) {
		light += vec3(0.75, 0.8, 1.0) * textureLod(line_map, place, 0.0).r * world_stars.z * 0.018 * smoothstep(0.0, 0.15, rise);
	}
	return light * shown;
}

vec3 outdoor_sky(vec3 dir_in, bool cubemap) {
	vec3 dir = dir_in;
	// The uniforms only change now and then (LightingRig._update_sky), for the sky's light on
	// everything. What is seen of it follows the globals, which change every frame, so it glides.
	vec3 sun_now = cubemap ? sun_direction : normalize(world_sun);
	vec3 moon_now = normalize(world_moon_direction);
	vec3 light = stars > 0.5 ? moon_now : sun_now;
	float air;
	vec3 color = cubemap ? sky_light(dir, horizon_color, zenith_color, light, glow, air)
			: sky_light(dir, world_horizon_color, world_zenith_color, light, world_sun_glow, air);
	color *= air;
	if (!cubemap) {
		float clear = world_haze.z;
		float sun = dot(dir, sun_now);
		color += disc_color * smoothstep(0.99988, 0.99995, sun) * world_sun_seen;
		float seen = max(stars, 1.0 - air);   // in daylight only from space
		if (seen > 0.01) {
			color += night_sky(dir, color, seen * clear);
		}
		float toward_moon = dot(dir, moon_now);
		if (toward_moon > cos(MOON_SIZE)) {
			// A ball lit from the side the sun is on: its phase. The dark part keeps a little
			// light reflected from the planet, so its face still shows up close.
			vec3 across = normalize(cross(moon_now, abs(moon_now.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
			vec3 upward = cross(across, moon_now);
			vec2 disc = vec2(dot(dir, across), dot(dir, upward)) / sin(MOON_SIZE * 0.5);
			float r = length(disc);
			if (r < 1.0) {
				vec3 normal = across * disc.x + upward * disc.y - moon_now * sqrt(1.0 - r * r);
				float sunlit = smoothstep(-0.05, 0.12, dot(normal, sun_now));
				float face = texture(moon_surface, disc * 0.5 + 0.5).r;
				float edge = 1.0 - smoothstep(0.93, 1.0, r);
				color = mix(color, vec3(1.0, 0.98, 0.94) * face * (sunlit * 2.4 + 0.035), edge * mix(0.35, 1.0, seen) * clear);
			}
		}
	}
	// Under water only what is overhead shows.
	if (world_haze.w > 0.5 && !cubemap) {
		color = mix(water_light(dir) * (1.0 + sun_shafts(dir)), color,
				smoothstep(0.15, 0.4, dir.y) * exp(-world_haze.x * world_under / max(dir.y, 0.15)));   // the water above takes its light
	}
	return color;
}

void sky() {
	// Inside the ground (photo mode): no sky, no planet below.
	COLOR = world_place.w > 0.5 ? INSIDE_GROUND_COLOR : outdoor_sky(EYEDIR, AT_CUBEMAP_PASS);
}
