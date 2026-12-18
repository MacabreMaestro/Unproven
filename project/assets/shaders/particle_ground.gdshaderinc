// The ground around the camera for weather particles (WeatherEffects._update_ground_map): a small
// picture of how far the ground is below the camera, in the particle box's own directions (so it
// includes the bend of the world), covering `ground_span` metres around `ground_centre`.

uniform sampler2D ground_map : filter_linear, repeat_disable;
uniform vec3 ground_centre = vec3(0.0);   // the picture's centre in the box's directions, from the box's centre:
                                          // its heights are counted from there
uniform float ground_span = 64.0;         // metres
uniform float ground_known = 0.0;         // 1 once the picture is made

// Height of the ground, in the box's directions, under a flat place in the box.
float ground_below(vec2 place) {
	if (ground_known < 0.5) {
		return -2.0;
	}
	return textureLod(ground_map, (place - ground_centre.xz) / ground_span + 0.5, 0.0).r + ground_centre.y;
}
