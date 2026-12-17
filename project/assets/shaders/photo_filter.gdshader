shader_type canvas_item;
// Photo mode's picture filters, over the 3D view and under the interface.

uniform sampler2D screen_texture : hint_screen_texture, filter_nearest;
uniform float saturation = 1.0;
uniform float contrast = 1.0;
uniform vec3 tint = vec3(1.0);
uniform float lift = 0.0;       // faded blacks
uniform float vignette = 0.0;
uniform float grain = 0.0;

void fragment() {
	vec3 c = texture(screen_texture, SCREEN_UV).rgb;
	float grey = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(grey), c, saturation) * tint;
	c = (c - 0.5) * contrast + 0.5;
	c = c * (1.0 - lift) + lift;
	vec2 from_center = SCREEN_UV - 0.5;
	c *= 1.0 - vignette * smoothstep(0.12, 0.55, dot(from_center, from_center) * 1.4);
	float noise = fract(sin(dot(FRAGCOORD.xy + fract(TIME) * 91.7, vec2(12.9898, 78.233))) * 43758.5453);
	COLOR = vec4(c + (noise - 0.5) * grain, 1.0);
}
