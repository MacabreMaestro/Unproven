// The waves that things make in water, and where a vehicle keeps it out (WaterMotion). The same for
// the sea, lakes and rivers. Needs world_common.gdshaderinc.

// Three squares of water around the camera, each coarser and wider than the last: r height (metres),
// g a step ago, b foam. Small things show in the first, ships in the last.
uniform sampler2D motion_near : filter_linear, repeat_enable, hint_default_black;
uniform sampler2D motion_middle : filter_linear, repeat_enable, hint_default_black;
uniform sampler2D motion_far : filter_linear, repeat_enable, hint_default_black;
uniform vec3 motion_cells = vec3(0.125, 1.0, 4.0);   // metres
uniform vec3 motion_shown = vec3(0.0);   // 0: nothing has moved in that one for a while
uniform vec2 motion_near_centre;         // flat places, wrapped every 4096 m, carried by the current
uniform vec2 motion_middle_centre;
uniform vec2 motion_far_centre;
uniform vec2 motion_drift;               // how far the current has carried the water
uniform float motion_share = 1.0;        // of the way from the last step to this one

uniform int dry_count = 0;             // vehicles with closed spaces in the water, up to 4
uniform mat4 dry_from_scene[4];        // into the box around their spaces, 0..1 along each side
uniform sampler3D dry_spaces_0 : filter_nearest, repeat_disable;
uniform sampler3D dry_spaces_1 : filter_nearest, repeat_disable;
uniform sampler3D dry_spaces_2 : filter_nearest, repeat_disable;
uniform sampler3D dry_spaces_3 : filter_nearest, repeat_disable;

float motion_height_at(sampler2D map, vec2 uv) {
	vec2 h = textureLod(map, uv, 0.0).rg;
	return mix(h.g, h.r, motion_share);
}

// How far into its square a place is: 1, 0 at the edge and outside.
float motion_in(vec2 p, vec2 centre, float side) {
	vec2 from = abs(mod(p - centre + 2048.0, 4096.0) - 2048.0) / side;
	return 1.0 - smoothstep(0.38, 0.47, max(from.x, from.y));
}

float motion_height_of(sampler2D map, vec2 p, vec2 centre, float cell) {
	float side = cell * float(textureSize(map, 0).x);
	float in_it = motion_in(p, centre, side);
	return in_it > 0.0 ? motion_height_at(map, p / side) * in_it : 0.0;
}

// Metres the surface is raised, for a mesh whose corners are `mesh_cell` metres apart: waves it is
// too coarse for only show in the light (motion_at).
float motion_height(vec2 place, float mesh_cell) {
	vec2 p = place - motion_drift;
	float height = 0.0;
	if (motion_shown.x > 0.0 && mesh_cell < 1.0) {
		height += motion_shown.x * motion_height_of(motion_near, p, motion_near_centre, motion_cells.x);
	}
	if (motion_shown.y > 0.0 && mesh_cell < 5.0) {
		height += motion_shown.y * motion_height_of(motion_middle, p, motion_middle_centre, motion_cells.y);
	}
	if (motion_shown.z > 0.0 && mesh_cell < 20.0) {
		height += motion_shown.z * motion_height_of(motion_far, p, motion_far_centre, motion_cells.z);
	}
	return height;
}

// Slope (east, south) and foam of one square.
vec3 motion_of(sampler2D map, vec2 p, vec2 centre, float cell, vec2 lean) {
	float texels = float(textureSize(map, 0).x);
	float side = cell * texels;
	float in_it = motion_in(p, centre, side);
	if (in_it <= 0.0) {
		return vec3(0.0);
	}
	// Seen at an angle, a crest hides what is behind it: looked up where the view meets the wave.
	p += lean * motion_height_at(map, p / side);
	vec2 uv = p / side;
	float one = 1.0 / texels;
	vec2 slope = vec2(motion_height_at(map, uv + vec2(one, 0.0)) - motion_height_at(map, uv - vec2(one, 0.0)),
			motion_height_at(map, uv + vec2(0.0, one)) - motion_height_at(map, uv - vec2(0.0, one))) / (2.0 * cell);
	return vec3(slope, textureLod(map, uv, 0.0).b) * in_it;
}

// How much of a place foam covers, of `much` of it there. `strands`: how many of them to 4096 m.
float motion_foam(vec2 p, float much, float strands, float blur) {
	vec2 q = vec2(p.x * 0.8 - p.y * 0.6, p.x * 0.6 + p.y * 0.8);
	float fine = 1.0 - abs(wrapped_noise(p, strands) + wrapped_noise(p + q * 0.5, strands * 2.0) * 0.6 - 0.8) * 2.4;
	fine = max(fine, 0.0) * 0.65 + wrapped_noise(p, strands * 0.25) * 0.35;
	float share = smoothstep(1.02 - much * 0.85, 1.35 - much * 0.85, fine + 0.18) * min(much * 1.4, 1.0);
	return mix(share, much * much * 0.7, blur);
}

// Slope (east, south) to add to the surface's, and foam 0..1. `to_eye`: unit, up is y. `pixel`: metres
// it covers there; ripples finer than that are left out.
vec3 motion_at(vec2 place, vec3 to_eye, float pixel) {
	vec3 out_ = vec3(0.0);
	float broad = 0.0;   // foam of the coarser squares
	if (motion_shown.x + motion_shown.y + motion_shown.z <= 0.0) {
		return out_;
	}
	vec2 p = place - motion_drift;
	vec2 lean = -to_eye.xz / max(abs(to_eye.y), 0.3);
	vec3 sharp = motion_shown * (1.0 - smoothstep(motion_cells * 1.5, motion_cells * 5.0, vec3(pixel)));
	if (sharp.x > 0.0) {
		out_ += sharp.x * motion_of(motion_near, p, motion_near_centre, motion_cells.x, lean);
	}
	if (sharp.y > 0.0) {
		vec3 one = sharp.y * motion_of(motion_middle, p, motion_middle_centre, motion_cells.y, lean);
		out_.xy += one.xy;
		broad = one.z;
	}
	if (sharp.z > 0.0) {
		vec3 one = sharp.z * motion_of(motion_far, p, motion_far_centre, motion_cells.z, lean);
		out_.xy += one.xy;
		broad = max(broad, one.z);
	}
	// Foam lies in strands and flecks that come apart as it goes; where a pixel covers several, they
	// blend to their share.
	if (out_.z > 0.01) {
		out_.z = motion_foam(p, out_.z, 12288.0, smoothstep(0.1, 0.5, pixel));
	}
	if (broad > 0.01) {
		out_.z = max(out_.z, motion_foam(p, broad, 3072.0, smoothstep(0.4, 2.0, pixel)));
	}
	return out_;
}

bool is_dry_in(sampler3D spaces, mat4 from_scene, vec3 at) {
	vec3 local = (from_scene * vec4(at, 1.0)).xyz;
	return all(greaterThan(local, vec3(0.0))) && all(lessThan(local, vec3(1.0))) && textureLod(spaces, local, 0.0).r > 0.5;
}

// Whether a place in the scene is in a closed space of a vehicle: no water is drawn there.
bool in_dry_space(vec3 at) {
	return (dry_count > 0 && is_dry_in(dry_spaces_0, dry_from_scene[0], at)) || (dry_count > 1 && is_dry_in(dry_spaces_1, dry_from_scene[1], at))
			|| (dry_count > 2 && is_dry_in(dry_spaces_2, dry_from_scene[2], at)) || (dry_count > 3 && is_dry_in(dry_spaces_3, dry_from_scene[3], at));
}
