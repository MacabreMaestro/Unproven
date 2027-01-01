// How plants stand and move, for the plants themselves and their shadows on the ground. Gusts roll
// over them with the wind, and whatever moves through them pushes them aside.
// Needs world_common.gdshaderinc.

uniform float sway = 1.0;             // how far the top moves
uniform float fade_distance = 250.0;
uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
// Wind (WeatherEffects). The gusts' place moves on steadily, so a change of speed never makes
// anything jump.
uniform vec2 wind = vec2(1.0, 0.3);   // m/s
uniform vec2 gust_offset = vec2(0.0); // metres
// Waves of wind that roll over whole fields and woods, like those on a shore: their direction, how
// far they have rolled (radians, counted from where the camera is: WeatherEffects), strength 0..1.
uniform vec4 wave = vec4(1.0, 0.0, 0.0, 0.2);
const float WAVE_LENGTH = 38.0;       // metres
// What is pushing plants aside: position in the scene, radius; and how hard, about -0.5..1 (it
// swings back past upright when let go: WorldView._push_plants).
uniform vec4 pushers[16];
uniform float push_strength[16];
uniform int pusher_count = 0;

// Radians a plant leans over at most. A blade bends along its length, so its tip lies flatter than
// that: at 0.73 about 20 degrees above the ground, never flat on it.
const float MOST_BENT = 0.73;

// Everything shrinks away just before the object view distance and grows when it is put there (`both`:
// INSTANCE_CUSTOM.w), so nothing pops in or out.
// None at all while the camera is inside the ground (photo mode): seen from below they'd float.
float plant_size(vec2 flat_at, float both) {
	if (world_place.w > 0.5) {
		return 0.0;
	}
	return (1.0 - smoothstep(0.8, 1.0, length(vec2(distance(flat_at, world_place.xz), world_place.y)) / fade_distance)) * item_shown(both);
}

// How far what moves through them pushes a plant with its foot at `base` aside (xy), and down (z).
vec3 pushed_aside(vec2 flat_at, vec3 base) {
	vec3 push = vec3(0.0);
	if (distance(flat_at, world_place.xz) < 80.0) {
		for (int i = 0; i < pusher_count; i++) {
			vec3 from = base - pushers[i].xyz;
			float radius = pushers[i].w + 0.45;
			float beside = length(from.xz);
			float near = (1.0 - smoothstep(0.35 * radius, radius, beside)) * (1.0 - smoothstep(pushers[i].w, pushers[i].w + 0.8, -from.y));
			push.xy += from.xz / max(beside, 0.05) * near * 0.85 * push_strength[i];
			push.z = max(push.z, near * max(push_strength[i], 0.0));
		}
	}
	return push;
}

// Moves a point of a plant, given from its foot at `base`. `height` 0..1, `chance` its own number.
vec3 plant_bend(vec3 point, vec2 flat_at, vec3 base, float height, float tallness, float chance) {
	float tall = height * height * tallness;
	float speed = length(wind);
	vec2 along = wind / max(speed, 0.01);
	// Broad gusts and smaller ones within them, rolling downwind.
	float gust = textureLod(noise, (flat_at - gust_offset) * (1.0 / 128.0), 1.0).r * 0.65
			+ textureLod(noise, (flat_at - gust_offset * 1.5) * (3.0 / 128.0), 1.0).r * 0.35;
	// Regular waves, but broken up by the gusts, so they are never a comb.
	float roll = 0.5 + 0.5 * sin(dot(flat_at - world_place.xz, wave.xy) * 6.2831853 / WAVE_LENGTH - wave.z + gust * 2.5);
	gust = mix(gust, gust * 0.45 + roll * 0.5, 0.65);
	float strength = 1.0 - exp(-speed * 0.07);
	vec2 lean = along * strength * (0.1 + 0.45 * strength + 0.9 * smoothstep(0.25, 0.8, gust));
	// Each plant also trembles a little in its own time, more in a strong wind.
	float own = chance * 6.2831853;
	float time = world_state.x;
	lean += vec2(sin(time * 2.1 + own), cos(time * 1.7 + own * 1.7)) * (0.025 + 0.05 * strength);
	lean += along * sin(time * 9.0 + own * 3.0) * 0.09 * strength * strength;
	lean *= sway;
	vec3 push = pushed_aside(flat_at, base);
	lean += push.xy;
	// Bend over without getting longer, giving way less and less the further it is bent (a hard
	// stop would make it twitch at the limit in a strong wind).
	float bent = MOST_BENT * tanh(length(lean) / MOST_BENT);
	point.xz += lean / max(length(lean), 0.001) * sin(bent) * tall;
	point.y -= (1.0 - cos(bent) * (1.0 - 0.35 * push.z)) * tall;
	return point;
}
