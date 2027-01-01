class_name ScatterMeshes
extends RefCounted
## Simple models for the small things on the ground (UnpTerrainView.set_scatter_mesh), about one
## unit tall. UV.y = height, which the scatter shader uses for colour and swaying.


## Each comes in a simple version too, for far away: fewer, wider leaves that cover about as much.
## (Not flat pictures: with this few triangles a picture costs more, because
## its see-through parts are drawn as well.)


## A tuft of seven thin blades.
static func grass(simple := false) -> Mesh:
	return _blades(3, 0.2, 0.12, 0.5, 0.55, &"grass", 11) if simple else _blades(7, 0.24, 0.055, 0.5, 0.55, &"grass", 11)


static func shrub(simple := false) -> Mesh:
	return _blades(5, 0.14, 0.4, 0.8, 1.0, &"shrub", 5) if simple else _blades(15, 0.16, 0.14, 0.75, 1.05, &"shrub", 5)


## A small fern: fronds that arch out from one foot, each a row of narrow points on both sides.
static func small_fern(simple := false) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 17
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var fronds := 4 if simple else 7
	var steps := 2 if simple else 3
	for i in fronds:
		var angle := TAU * (i + rng.randf() * 0.5) / fronds
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var aside := out.cross(Vector3.UP)
		var length := rng.randf_range(0.5, 0.72)
		var rise := rng.randf_range(0.8, 1.5)
		var spine := PackedVector3Array()
		for k in steps + 1:
			var s := float(k) / steps
			spine.append(out * length * s + Vector3.UP * length * (rise * s - (rise * 0.8) * s * s))
		for k in steps:
			var wide := (0.34 if simple else 0.22) * (1.0 - 0.75 * float(k) / steps)
			for hand: float in [-1.0, 1.0]:
				_triangle(tool, spine[k], spine[k + 1], spine[k].lerp(spine[k + 1], 1.1) + aside * hand * wide + Vector3.DOWN * wide * 0.25, Vector3.UP)
	tool.index()   # corners that meet are bent by the wind once, not once for each triangle
	tool.set_material(MaterialLibrary.get_material(&"small_fern"))
	return tool.commit()


static func _blades(count: int, spread: float, width: float, height: float, lean: float, material: StringName, random_seed: int) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_normal(Vector3.UP)
	for i in count:
		var angle := TAU * (i + rng.randf() * 0.7) / count
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var root := out * spread * rng.randf_range(0.2, 1.0)
		var side := out.cross(Vector3.UP).rotated(Vector3.UP, rng.randf_range(-0.8, 0.8)) * width * 0.5
		var tip := root + out * lean * rng.randf_range(0.15, 0.6) * height + Vector3.UP * height * rng.randf_range(0.65, 1.0)
		for corner: Array in [[root - side, 0.0], [root + side, 0.0], [tip, 1.0]]:
			tool.set_uv(Vector2(0.0, corner[1]))
			tool.add_vertex(corner[0])
	tool.set_material(MaterialLibrary.get_material(material))
	return tool.commit()


## Long strings of seagrass: few, narrow, and in more pieces, so they trail in the swell.
static func long_grass(simple := false) -> Mesh:
	return _ribbons(33, 3 if simple else 5, 3 if simple else 8, 0.05 if simple else 0.026, 0.16)


## A tuft of long ribbons, each in a few straight pieces so a swell can run up them.
static func seagrass(simple := false) -> Mesh:
	return _ribbons(21, 4 if simple else 7, 2 if simple else 4, 0.075 if simple else 0.042, 0.3)


static func _ribbons(random_seed: int, count: int, pieces: int, width: float, spread: float) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in count:
		var angle := TAU * (i + rng.randf() * 0.6) / count
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var root := out * rng.randf_range(0.04, spread)
		var side := out.cross(Vector3.UP).rotated(Vector3.UP, rng.randf_range(-1.0, 1.0))
		var tall := rng.randf_range(0.6, 1.0)
		_ribbon(tool, root, root + out * rng.randf_range(0.05, 0.25) + Vector3.UP * tall, side * width, pieces)
	tool.set_material(MaterialLibrary.get_material(&"seagrass"))
	return tool.commit()


## Tall weeds: a few thin stems with pointed leaves on both sides all the way up.
static func weed(simple := false) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 8
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 2 if simple else 4:
		var angle := TAU * (i + rng.randf() * 0.5) / 4.0
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var root := out * rng.randf_range(0.05, 0.3)
		var tall := 1.0 if i == 0 else rng.randf_range(0.5, 0.9)
		var tip := root + out * 0.1 + Vector3.UP * tall
		_ribbon(tool, root, tip, out.cross(Vector3.UP) * 0.02, 2 if simple else 5)
		var leaves := 6 if simple else 13
		for k in leaves:
			var t := (k + 0.8) / (leaves + 0.5)
			var from := root.lerp(tip, t)
			var way := Vector3.RIGHT.rotated(Vector3.UP, k * 2.4 + i)
			var length := (0.52 if simple else 0.42) * (1.15 - 0.7 * t)
			var middle := from + way * length * 0.45 + Vector3.UP * 0.02
			var across := way.cross(Vector3.UP) * length * (0.26 if simple else 0.17)
			_triangle(tool, from, middle + across, middle - across)
			_triangle(tool, middle - across, middle + across, from + way * length + Vector3.UP * 0.05)
	tool.set_material(MaterialLibrary.get_material(&"weed"))
	return tool.commit()


static func _ribbon(tool: SurfaceTool, root: Vector3, tip: Vector3, side: Vector3, pieces: int) -> void:
	for k in pieces:
		var low := root.lerp(tip, float(k) / pieces)
		var high := root.lerp(tip, float(k + 1) / pieces)
		var a := side * (1.0 - 0.5 * k / pieces)
		var b := side * (1.0 - 0.5 * (k + 1) / pieces)
		if k == pieces - 1:
			_triangle(tool, low - a, low + a, high)
		else:
			_triangle(tool, low - a, low + a, high + b)
			_triangle(tool, low - a, high + b, high - b)


## `normal`: none: across its face. Plants on land are lit as the ground under them whatever it is
## (scatter.gdshader), so theirs can all be the same, and index() can share the corners that meet.
static func _triangle(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, normal := Vector3.ZERO) -> void:
	tool.set_normal((b - a).cross(c - a).normalized() if normal == Vector3.ZERO else normal)
	for p: Vector3 in [a, b, c]:
		tool.set_uv(Vector2(0.0, clampf(p.y, 0.0, 1.0)))
		tool.add_vertex(p)


enum Stone { ROUND, FLAT, TALL, POINTED }


## A lump with flat facets, sunk a little into the ground. Most are worn: broad facets around an
## even shape. Pointed ones are broken rock: fewer facets, sharp edges.
static func stone(kind: Stone, simple := false) -> Mesh:
	return _simple_stone(kind) if simple else _stone_of(UnpWorldSurface.get_stone_shape(kind), [0.72, 0.4, 1.05, 1.2][kind])


## `faces`: three corners each, anticlockwise from outside.
static func _stone_of(faces: PackedVector3Array, tall: float) -> Mesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, faces.size(), 3):
		tool.set_normal((faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i]).normalized())
		for corner: int in [i, i + 2, i + 1]:
			tool.set_uv(Vector2(0.0, clampf(faces[corner].y / tall, 0.0, 1.0)))
			tool.add_vertex(faces[corner])
	tool.set_material(MaterialLibrary.get_material(&"pebble"))
	return tool.commit()


## For far away: four sides and two levels.
static func _simple_stone(kind: Stone) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = [3, 14, 25, 36][kind]
	var sharp := kind == Stone.POINTED
	var size: Vector3 = [Vector3(0.95, 0.72, 0.85), Vector3(1.15, 0.4, 0.95), Vector3(0.7, 1.05, 0.62), Vector3(0.8, 1.2, 0.7)][kind]
	const SIDES := 4
	const LEVELS: Array[float] = [-0.3, 0.45]
	var outline := PackedFloat32Array()   # broad dents and bulges from top to bottom, so it isn't an egg
	for i in SIDES:
		outline.append(rng.randf_range(0.72, 1.12) if sharp else rng.randf_range(0.86, 1.08))
	var lean := Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))
	var rings: Array[PackedVector3Array] = []
	for level in LEVELS:
		var width := 1.0 - 0.75 * maxf(level, 0.0) if sharp else sqrt(1.0 - level * level)
		var points := PackedVector3Array()
		for i in SIDES:
			var angle := TAU * (i + rng.randf_range(-0.16, 0.16) + 0.5 * (rings.size() % 2)) / SIDES
			var out := width * outline[i] * rng.randf_range(0.95, 1.05)
			points.append(Vector3(cos(angle) * out, level + rng.randf_range(-0.04, 0.04), sin(angle) * out) * size + lean * maxf(level, 0.0))
		rings.append(points)
	var top := Vector3(0.0, size.y, 0.0) + lean
	var faces := PackedVector3Array()
	for i in SIDES:
		var j := (i + 1) % SIDES
		faces.append_array([rings[0][i], rings[1][i], rings[0][j], rings[1][i], rings[1][j], rings[0][j], rings[1][i], top, rings[1][j]])
	return _stone_of(faces, size.y)
