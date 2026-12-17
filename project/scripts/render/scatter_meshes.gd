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


enum Stone { ROUND, FLAT, TALL, POINTED }


## A lump with flat facets, sunk a little into the ground. Most stones are worn smooth: many small
## facets around an even shape. Pointed ones are broken rock: few facets, sharp edges.
static func stone(kind: Stone, simple := false) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = [3, 14, 25, 36][kind]
	var sharp := kind == Stone.POINTED
	var size: Vector3 = [Vector3(0.95, 0.72, 0.85), Vector3(1.15, 0.4, 0.95), Vector3(0.7, 1.05, 0.62), Vector3(0.8, 1.2, 0.7)][kind]
	var sides := 4 if simple else (6 if sharp else 9)
	var levels: Array = [-0.3, 0.45] if simple else ([-0.35, 0.15, 0.6] if sharp else [-0.4, 0.0, 0.42, 0.78])
	var outline := PackedFloat32Array()   # broad dents and bulges from top to bottom, so it isn't an egg
	for i in sides:
		outline.append(rng.randf_range(0.72, 1.12) if sharp else rng.randf_range(0.86, 1.08))
	var lean := Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))
	var rings: Array[PackedVector3Array] = []
	for level: float in levels:
		var width := 1.0 - 0.75 * maxf(level, 0.0) if sharp else sqrt(1.0 - level * level)
		var points := PackedVector3Array()
		for i in sides:
			var angle := TAU * (i + rng.randf_range(-0.16, 0.16) + 0.5 * (rings.size() % 2)) / sides
			var out := width * outline[i] * rng.randf_range(0.95, 1.05)
			points.append(Vector3(cos(angle) * out, level + rng.randf_range(-0.04, 0.04), sin(angle) * out) * size + lean * maxf(level, 0.0))
		rings.append(points)
	var top := Vector3(0.0, size.y, 0.0) + lean
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var face := func(a: Vector3, b: Vector3, c: Vector3) -> void:
		tool.set_normal((b - a).cross(c - a).normalized())
		for p: Vector3 in [a, c, b]:
			tool.set_uv(Vector2(0.0, clampf(p.y / size.y, 0.0, 1.0)))
			tool.add_vertex(p)
	for i in sides:
		var j := (i + 1) % sides
		for ring in rings.size() - 1:
			var low := rings[ring]
			var high := rings[ring + 1]
			if ring % 2 == 0:   # every other ring is turned half a side
				face.call(low[i], high[i], low[j])
				face.call(high[i], high[j], low[j])
			else:
				face.call(low[i], high[i], high[j])
				face.call(low[i], high[j], low[j])
		face.call(rings[-1][i], top, rings[-1][j])
	tool.set_material(MaterialLibrary.get_material(&"pebble"))
	return tool.commit()
