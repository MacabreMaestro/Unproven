// Where the clouds are: the weather around the camera (UnpWeather.picture) filled in with patterns
// that follow from the world's seed and clock. CloudLayer sets all of it. Places are metres from
// the camera on the flat plane. Needs world_common.gdshaderinc.

uniform sampler2D cover_map : filter_linear_mipmap, repeat_enable;
// Two pictures of the weather, of moments a little apart, blended by `weather_blend`:
// cloud, rain, storm, tower.
uniform sampler2D weather_map : filter_linear_mipmap, repeat_disable;
uniform sampler2D weather_next : filter_linear_mipmap, repeat_disable;
uniform vec2 weather_at = vec2(0.5);     // the camera's place in them
uniform float weather_extent = 192000.0; // metres
uniform vec2 next_at = vec2(0.5);
uniform float next_extent = 192000.0;
uniform float weather_blend = 0.0;
// Two patterns of different size and direction, so neither is seen to repeat. They have moved
// along with the weather; `lag_at` is the broad one moving a little slower, so shapes change.
uniform vec2 broad_at = vec2(0.0);
uniform vec2 lag_at = vec2(0.0);
uniform float broad_turns = 0.0000153;   // per metre
uniform vec2 small_at = vec2(0.0);
uniform vec2 group_at = vec2(0.0);       // the broad pattern again, about three times larger: groups of clouds
uniform float group_turns = 0.000005;
uniform vec2 small_turns = vec2(0.00002, 0.000013);

const float CLOUD_BOTTOM = 1500.0;       // as in cloud_layer.gd
const float CLOUD_TOP = 3300.0;

vec4 weather_near(vec2 flat_at, float blur) {
	return mix(textureLod(weather_map, weather_at + flat_at / weather_extent, blur),
			textureLod(weather_next, next_at + flat_at / next_extent, blur), weather_blend);
}

// 0..1; the sky is covered where it is above the edge. `blur`: mip level.
float cloud_pattern(vec2 flat_at, float blur) {
	vec2 broad = broad_at + flat_at * broad_turns;
	vec2 small = small_at + vec2(flat_at.x * small_turns.x - flat_at.y * small_turns.y, flat_at.x * small_turns.y + flat_at.y * small_turns.x);
	vec2 lag = lag_at + flat_at * broad_turns;
	return (textureLod(cover_map, broad, blur).r + textureLod(cover_map, lag + vec2(0.37, 0.61), blur).r
			+ textureLod(cover_map, small, blur + 0.8).r) / 3.0;
}

// The pattern is above this over `share` of the sky.
float cloud_edge(float share) {
	float s = clamp(share, 0.004, 0.996);
	return 0.5 + 0.1 * log((1.0 - s) / s);
}

// Clouds come in groups: a very broad, slow pattern makes the sky cloudier in some stretches and
// clear in others, as much each way, so the share of the sky that is covered stays the same.
float cloud_grouping(vec2 flat_at, float blur) {
	vec2 at = (group_at + flat_at * group_turns).yx + vec2(0.71, 0.19);
	return (textureLod(cover_map, at, blur + 1.0).r - 0.5) * 0.32;
}

// x: is there cloud here (0..1, sharp at the edge); y: how deep inside a cloud the place is (0..1,
// only the middle of a big cloud reaches 1), for its height.
vec2 cloud_body_depth(vec2 flat_at, float share, float blur) {
	float edge = cloud_edge(share) - cloud_grouping(flat_at, blur);
	float pattern = cloud_pattern(flat_at, blur);
	float there = smoothstep(0.0, 0.03, share);
	// The height follows the pattern smoothed over a few kilometres: a small bright spot of it can
	// not make a narrow column, only the middle of a wide mass rises high.
	vec2 broad = broad_at + flat_at * broad_turns;
	vec2 lag = lag_at + flat_at * broad_turns;
	float smooth_pattern = (textureLod(cover_map, broad, blur + 2.5).r + textureLod(cover_map, lag + vec2(0.37, 0.61), blur + 2.5).r) * 0.5;
	float depth = smoothstep(edge - 0.06, edge + 0.3, smooth_pattern) * smoothstep(edge - 0.02, edge + 0.3, pattern);
	return vec2(smoothstep(edge - 0.02, edge + 0.16, pattern), depth) * there;
}

float cloud_body(vec2 flat_at, float share, float blur) {
	return cloud_body_depth(flat_at, share, blur).x;
}
