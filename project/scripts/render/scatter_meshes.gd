class_name ScatterMeshes
extends RefCounted
## Simple models for the small things on the ground (UnpTerrainView.set_scatter_mesh), about one
## unit tall. UV.y = height, which the scatter shader uses for colour and swaying.


## A tuft of seven thin blades.
static func grass() -> Mesh:
	return _blades(7, 0.24, 0.055, 0.5, 0.55, &"grass", 11)


static func shrub() -> Mesh:
	return _blades(15, 0.16, 0.14, 0.75, 1.05, &"shrub", 5)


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


## A rough, flat-sided lump, sunk a little into the ground.
static func stone() -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var rings: Array[PackedVector3Array] = []
	for ring: Vector2 in [Vector2(0.85, -0.25), Vector2(1.0, 0.2), Vector2(0.6, 0.62)]:
		var points := PackedVector3Array()
		for i in 6:
			var angle := TAU * (i + rng.randf_range(-0.2, 0.2)) / 6.0
			points.append(Vector3(cos(angle) * ring.x * rng.randf_range(0.8, 1.1), ring.y + rng.randf_range(-0.08, 0.08), sin(angle) * ring.x * rng.randf_range(0.7, 1.0)))
		rings.append(points)
	var top := Vector3(0.05, 0.78, -0.04)
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var face := func(a: Vector3, b: Vector3, c: Vector3) -> void:
		tool.set_normal((c - a).cross(b - a).normalized())
		for p: Vector3 in [a, b, c]:
			tool.set_uv(Vector2(0.0, clampf(p.y, 0.0, 1.0)))
			tool.add_vertex(p)
	for i in 6:
		var j := (i + 1) % 6
		for ring in 2:
			face.call(rings[ring][i], rings[ring + 1][j], rings[ring][j])
			face.call(rings[ring][i], rings[ring + 1][i], rings[ring + 1][j])
		face.call(rings[2][i], top, rings[2][j])
	tool.set_material(MaterialLibrary.get_material(&"pebble"))
	return tool.commit()
