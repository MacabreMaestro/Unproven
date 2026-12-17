// Where the clouds are: the weather around the camera (UnpWeather.picture) filled in with patterns
// that follow from the world's seed and clock. CloudLayer sets all of it. Places are metres from
// the camera on the flat plane. Needs world_common.gdshaderinc.

uniform sampler2D cover_map : filter_linear_mipmap, repeat_enable;
uniform sampler2D weather_map : filter_linear_mipmap, repeat_disable;   // cloud, rain, storm, tower
uniform vec2 weather_at = vec2(0.5);     // the camera's place in it
uniform float weather_extent = 192000.0; // metres
// Two patterns of different size and direction, so neither is seen to repeat.
uniform vec2 broad_at = vec2(0.0);
uniform float broad_turns = 0.0000153;   // per metre
uniform vec2 small_at = vec2(0.0);
uniform vec2 small_turns = vec2(0.00002, 0.000013);
uniform vec2 drift = vec2(0.0);

const float CLOUD_BOTTOM = 1500.0;       // as in cloud_layer.gd
const float CLOUD_TOP = 3300.0;

vec4 weather_near(vec2 flat_at, float blur) {
	return textureLod(weather_map, weather_at + flat_at / weather_extent, blur);
}

// 0..1; the sky is covered where it is above the edge. `blur`: mip level.
float cloud_pattern(vec2 flat_at, float blur) {
	vec2 broad = broad_at + flat_at * broad_turns;
	vec2 small = small_at + vec2(flat_at.x * small_turns.x - flat_at.y * small_turns.y, flat_at.x * small_turns.y + flat_at.y * small_turns.x);
	return (textureLod(cover_map, broad + drift, blur).r + textureLod(cover_map, broad - drift, blur).r
			+ textureLod(cover_map, small, blur + 0.8).r) / 3.0;
}

// The pattern is above this over `share` of the sky.
float cloud_edge(float share) {
	float s = clamp(share, 0.004, 0.996);
	return 0.5 + 0.1 * log((1.0 - s) / s);
}

float cloud_body(vec2 flat_at, float share, float blur) {
	float edge = cloud_edge(share);
	return smoothstep(edge - 0.02, edge + 0.16, cloud_pattern(flat_at, blur)) * smoothstep(0.0, 0.03, share);
}
