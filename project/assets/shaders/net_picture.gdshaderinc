// The picture of the whole map (UnpWorldMap.to_ground_image; alpha = land), laid over the ground: what
// everything fades into from high up. WorldView sets it. A world smaller than the Earth repeats, as
// the ground itself does.

uniform sampler2D net_picture : source_color, filter_linear_mipmap, repeat_disable;   // square (net.h)
uniform vec2 net_at = vec2(0.5);        // the scene's origin on it
uniform float net_side = 225000.0;      // metres

// Every other copy of the square is upside down.
vec2 on_net(vec2 uv) {
	vec2 square = floor(uv);
	uv -= square;
	return mod(square.x + square.y, 2.0) > 0.5 ? 1.0 - uv : uv;
}

// `metres`: how much ground a pixel covers.
vec4 ground_picture(vec2 flat_at, float metres) {
	float level = log2(max(metres / net_side * float(textureSize(net_picture, 0).x), 1.0));
	return textureLod(net_picture, on_net(net_at + flat_at / net_side), level);
}
