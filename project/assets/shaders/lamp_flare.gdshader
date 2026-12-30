shader_type spatial;
// The glow of a lit lamp seen from far off (ControlLook): a soft dot facing the camera at the
// lamp, never smaller on screen than a few pixels, so that a light on a mast is a point in the
// night a long way off. Close up, where the bulb itself is seen, it fades away. Depth tested, so
// that a wall in front of the lamp hides it. Drawn after the fog on the screen: it takes away itself
// what the fog on the way hides.
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform, fog_disabled;

global uniform float world_murk;     // fog and rain at the camera, 0..1 (CloudLayer)
instance uniform vec3 flare_color = vec3(0.0);
uniform float least_angle = 0.012;   // radians across: the smallest it is drawn (about 8 pixels)
uniform float own_size = 0.25;       // metres across, close up
uniform float seen_from = 30.0;      // metres: closer, it fades out
uniform float toward = 0.12;         // metres it is drawn toward the camera, out of its own glass

varying float strength;

void vertex() {
	vec3 centre = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float far = length(centre);
	float across = max(own_size, far * least_angle);
	centre -= normalize(centre) * toward;
	strength = smoothstep(seen_from * 0.5, seen_from, far) * exp(-0.025 * world_murk * world_murk * far);
	VERTEX = centre + vec3(VERTEX.xy * across, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float r = length(UV - vec2(0.5)) * 2.0;
	float glow = clamp(1.0 - r, 0.0, 1.0);
	glow = glow * glow + smoothstep(0.55, 0.25, r);   // a soft halo round a bright middle
	ALBEDO = flare_color * glow * strength;
}
