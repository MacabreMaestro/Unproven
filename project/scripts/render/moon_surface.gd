class_name MoonSurface
extends RefCounted
## The face of the moon: dark plains, craters with bright rims, hills and bumps. Made once from a
## fixed seed, so it is the same moon in every world and for every player. The sky shader shows
## it; heights() is kept apart so a walkable moon could later be built from the same shapes.

const SEED := 0x4D30_0E11
const SIZE := 256                # pixels across
const CRATERS := 260

static var _texture: ImageTexture


## The picture for the sky (grey, with mipmaps). Made the first time it is asked for.
static func texture() -> ImageTexture:
	if _texture == null:
		var image := picture(SIZE)
		image.generate_mipmaps()
		_texture = ImageTexture.create_from_image(image)
	return _texture


## Height of the surface over the disc, about -1..1, `size` x `size` values row by row.
static func heights(size: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var noise := FastNoiseLite.new()
	noise.seed = SEED
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_octaves = 5
	noise.frequency = 3.0 / size
	var out := PackedFloat32Array()
	out.resize(size * size)
	for y in size:
		for x in size:
			out[y * size + x] = noise.get_noise_2d(x, y) * 0.35
	# Craters: many small ones, few large. A bowl, a raised rim, and a bit of throw-out around it.
	for i in CRATERS:
		var radius := size * 0.012 / pow(maxf(rng.randf(), 0.02), 0.55)
		radius = minf(radius, size * 0.16)
		var centre := Vector2(rng.randf() * size, rng.randf() * size)
		var depth := rng.randf_range(0.25, 0.6)
		var reach := int(ceil(radius * 1.8))
		for y in range(maxi(0, int(centre.y) - reach), mini(size, int(centre.y) + reach + 1)):
			for x in range(maxi(0, int(centre.x) - reach), mini(size, int(centre.x) + reach + 1)):
				var r := Vector2(x, y).distance_to(centre) / radius
				if r >= 1.8:
					continue
				var shape := 0.0
				if r < 1.0:
					shape = (r * r - 1.0) * depth + 0.25 * depth * smoothstep(0.7, 1.0, r)
				else:
					shape = 0.25 * depth * (1.0 - smoothstep(1.0, 1.8, r))
				out[y * size + x] += shape
	return out


## Brightness of the surface lit evenly: plains darker, highlands and young craters lighter.
static func picture(size: int) -> Image:
	var height := heights(size)
	var plains := FastNoiseLite.new()
	plains.seed = SEED + 7
	plains.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	plains.fractal_octaves = 3
	plains.frequency = 1.4 / size
	var bytes := PackedByteArray()
	bytes.resize(size * size)
	for y in size:
		for x in size:
			var h := height[y * size + x]
			# Lit a little from one side, so the shapes read even at full moon.
			var east := height[y * size + mini(x + 1, size - 1)] - height[y * size + maxi(x - 1, 0)]
			var dark := smoothstep(0.05, 0.35, plains.get_noise_2d(x, y))
			var value := 0.68 - 0.3 * dark + 0.12 * h + 0.9 * east
			bytes[y * size + x] = int(clampf(value, 0.05, 1.0) * 255.0)
	return Image.create_from_data(size, size, false, Image.FORMAT_L8, bytes)
