class_name TreeMeshes
extends RefCounted
## Models of trees and bushes, grown by rule, all of them plain polygons: crowns are lumps with flat
## faces, spruces are tiers of points, cacti have edges for ribs. Several of each kind
## (src/core/worldgen/forest.h: kTreeVariants). Each is one unit tall and stands on the origin; its
## wood and its leaves are separate surfaces. What the shader (tree.gdshader) reads: UV = place
## around the branch, or for leaves on their face; UV2 = how far out on its branch, height; COLOR = light inside the crown, a
## number for each lump of leaves, a number for each face.

enum Kind { SPRUCE, PINE, OAK, BIRCH, MAPLE, GNARLY, CACTUS, BUSH, DRY_BUSH, PALM, RAINFOREST, FERN, JUNGLE, DEAD }

const VARIANTS: Array[int] = [3, 3, 4, 3, 4, 4, 8, 3, 2, 2, 4, 3, 2, 7]   # as in forest.h

var _wood := SurfaceTool.new()
var _leaves := SurfaceTool.new()
var _has_leaves := false
var _rng := RandomNumberGenerator.new()
var _crown := Vector3(0.0, 0.6, 0.0)   # leaves are lit as part of a ball around this
var _crown_size := 0.45

static var _ball_points := PackedVector3Array()   # see _ball()
static var _ball_faces := {}                       # detail -> PackedInt32Array


static func create(kind: Kind, variant: int) -> ArrayMesh:
	return new()._grow(kind, variant)


static func is_bush(kind: Kind) -> bool:
	return kind == Kind.BUSH or kind == Kind.DRY_BUSH or kind == Kind.FERN or kind == Kind.JUNGLE


func _grow(kind: Kind, variant: int) -> ArrayMesh:
	_rng.seed = 7100 + kind * 10 + variant
	_wood.begin(Mesh.PRIMITIVE_TRIANGLES)
	_leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	match kind:
		Kind.SPRUCE: _spruce(variant)
		Kind.PINE: _pine(variant)
		Kind.OAK: _broadleaf(0.032, 0.3, 0.27, 6 + variant % 3, 0.19, Vector3(1.1, 0.82, 1.1), 0.82)
		Kind.BIRCH: _birch(variant)
		Kind.MAPLE: _broadleaf(0.024, 0.24, 0.2, 7 + variant % 2, 0.175, Vector3(1.0, 1.0, 1.0), 0.84)
		Kind.GNARLY: _gnarly(variant)
		Kind.CACTUS: _cactus(variant)
		Kind.BUSH: _bush(variant)
		Kind.DRY_BUSH: _dry_bush()
		Kind.PALM: _palm(variant)
		Kind.RAINFOREST: _rainforest(variant)
		Kind.FERN: _fern(variant)
		Kind.JUNGLE: _jungle(variant)
		Kind.DEAD: _dead(variant)
	var bush := is_bush(kind)
	_wood.set_material(MaterialLibrary.get_material(&"bush_wood" if bush else &"tree_wood"))
	var mesh := _wood.commit()
	if _has_leaves:
		_leaves.set_material(MaterialLibrary.get_material(&"bush_leaves" if bush else &"tree_leaves"))
		_leaves.commit(mesh)
	return mesh


# ------------------------------------------------------------------ parts

## One flat face. `out`: how far out on their branch its corners are.
func _face(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, away_from: Vector3, number: float,
		out := Vector3.ONE, around := Vector3.ZERO) -> void:
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 1e-14:
		return
	normal = normal.normalized()
	if normal.dot((a + b + c) / 3.0 - away_from) < 0.0:
		normal = -normal
	var tone := _rng.randf()
	var corners: Array[Vector3] = [a, b, c]
	var flat := tool == _leaves   # their texture lies on each face as it is
	var across := normal.cross(Vector3.UP if absf(normal.y) < 0.95 else Vector3.RIGHT).normalized()
	var along := across.cross(normal)
	for i in 3:
		tool.set_normal(normal)
		tool.set_uv(Vector2(corners[i].dot(across), corners[i].dot(along)) if flat else Vector2(around[i], clampf(corners[i].y, 0.0, 1.0)))
		tool.set_uv2(Vector2(out[i], clampf(corners[i].y, 0.0, 1.0)))
		tool.set_color(Color(_light_at(corners[i]), number, tone))
		tool.add_vertex(corners[i])


## How much light gets to a point of the crown: little near its middle and low down.
func _light_at(p: Vector3) -> float:
	var from := (p - _crown) / _crown_size
	return clampf(0.3 + 0.6 * from.length() + 0.35 * from.y, 0.12, 1.0)


## A branch along a line of points, `radii` at each, with `sides` flat sides. `rib` < 1: every other
## edge lies that much closer in, which makes ribs.
func _branch(points: PackedVector3Array, radii: PackedFloat32Array, sides: int, out_from := 0.0, out_to := 0.0, rib := 1.0) -> void:
	var rings: Array[PackedVector3Array] = []
	var side := Vector3.ZERO
	for i in points.size():
		var along := (points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]).normalized()
		if side == Vector3.ZERO:
			side = along.cross(Vector3.FORWARD if absf(along.z) < 0.9 else Vector3.RIGHT)
		side = (side - along * side.dot(along)).normalized()   # carried along, so it never twists
		var other := along.cross(side)
		var ring := PackedVector3Array()
		for s in sides:
			var angle := TAU * s / sides
			ring.append(points[i] + (side * cos(angle) + other * sin(angle)) * radii[i] * (rib if s % 2 == 1 else 1.0))
		rings.append(ring)
	for i in points.size() - 1:
		var middle := (points[i] + points[i + 1]) * 0.5
		var o0 := lerpf(out_from, out_to, float(i) / (points.size() - 1))
		var o1 := lerpf(out_from, out_to, float(i + 1) / (points.size() - 1))
		for s in sides:
			var n := (s + 1) % sides
			var u0 := float(s) / sides
			var u1 := float(s + 1) / sides
			_face(_wood, rings[i][s], rings[i + 1][s], rings[i][n], middle, 0.0, Vector3(o0, o1, o0), Vector3(u0, u0, u1))
			_face(_wood, rings[i][n], rings[i + 1][s], rings[i + 1][n], middle, 0.0, Vector3(o0, o1, o1), Vector3(u1, u0, u1))


## A lump of leaves: a ball of flat faces, pushed about, with points sticking out here and there.
func _lump(at: Vector3, size: float, shape := Vector3.ONE, detail := 1, rough := 0.2) -> void:
	_has_leaves = true
	var faces := _ball(detail)
	var turn := Basis.from_euler(Vector3(_rng.randf() * TAU, _rng.randf() * TAU, 0.0))
	var points := PackedVector3Array()
	for p in _ball_points:
		points.append(at + (turn * p) * shape * size * _rng.randf_range(1.0 - rough, 1.0 + rough * 0.6))
	var number := _rng.randf()
	for i in range(0, faces.size(), 3):
		var a := points[faces[i]]
		var b := points[faces[i + 1]]
		var c := points[faces[i + 2]]
		if _rng.randf() < 0.3:
			var middle := (a + b + c) / 3.0
			var tip := middle + (middle - at) * _rng.randf_range(0.16, 0.34) + Vector3.DOWN * size * 0.05
			_face(_leaves, a, b, tip, at, number)
			_face(_leaves, b, c, tip, at, number)
			_face(_leaves, c, a, tip, at, number)
		else:
			_face(_leaves, a, b, c, at, number)


## The 20 faces of an icosahedron (detail 0), each cut in four (detail 1).
static func _ball(detail: int) -> PackedInt32Array:
	if _ball_faces.is_empty():
		var t := (1.0 + sqrt(5.0)) / 2.0
		for p: Vector3 in [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t),
				Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]:
			_ball_points.append(p.normalized())
		var coarse := PackedInt32Array([0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
			3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1])
		var fine := PackedInt32Array()
		var between := {}
		var half := func(i: int, j: int) -> int:
			var key := Vector2i(mini(i, j), maxi(i, j))
			if not between.has(key):
				_ball_points.append((_ball_points[i] + _ball_points[j]).normalized())
				between[key] = _ball_points.size() - 1
			return between[key]
		for i in range(0, coarse.size(), 3):
			var a := coarse[i]
			var b := coarse[i + 1]
			var c := coarse[i + 2]
			var ab: int = half.call(a, b)
			var bc: int = half.call(b, c)
			var ca: int = half.call(c, a)
			fine.append_array(PackedInt32Array([a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]))
		_ball_faces[0] = coarse
		_ball_faces[1] = fine
	return _ball_faces[detail]


func _any(amount: float) -> Vector3:
	return Vector3(_rng.randf_range(-amount, amount), _rng.randf_range(-amount, amount), _rng.randf_range(-amount, amount))


## Bare twigs inside a lump, to be seen when its leaves have fallen.
func _twigs(at: Vector3, from: Vector3, size: float, count: int, thick: float) -> void:
	for i in count:
		var end := at + ((at - from).normalized() * 0.5 + _any(0.8) + Vector3.UP * 0.3).normalized() * size * 0.85
		_branch(PackedVector3Array([from.lerp(at, 0.75), end]), PackedFloat32Array([thick, thick * 0.25]), 3, 0.4, 1.0)


# ------------------------------------------------------------------ kinds

## A straight trunk with tiers of points that hang a little, each narrower than the one below.
func _spruce(variant: int) -> void:
	_crown = Vector3(0.0, 0.4, 0.0)
	_crown_size = 0.5
	_has_leaves = true
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.004, 0.5, 0.0), Vector3(0.0, 0.94, 0.0)]), PackedFloat32Array([0.02, 0.011, 0.002]), 5)
	var spread: float = [0.25, 0.19, 0.22][variant]
	var tiers: int = [9, 11, 8][variant]
	var foot: float = [0.1, 0.07, 0.17][variant]
	for tier in tiers:
		var t := float(tier) / (tiers - 1)
		var rim := lerpf(foot, 0.87, pow(t, 0.93))
		var width := spread * pow(1.0 - t, 0.85) + 0.035
		var top := Vector3(0.0, minf(rim + 0.12 + width * 0.35, 1.0) if tier < tiers - 1 else 1.0, 0.0)
		var under := Vector3(0.0, rim + width * 0.22, 0.0)
		var points := 14 if t < 0.4 else (12 if t < 0.75 else 8)
		var turn := _rng.randf() * TAU
		var edge := PackedVector3Array()
		for i in points:
			var angle := turn + TAU * (i + _rng.randf_range(-0.2, 0.2)) / points
			var reach := width * (_rng.randf_range(0.92, 1.12) if i % 2 == 0 else _rng.randf_range(0.58, 0.72))
			edge.append(Vector3(cos(angle) * reach, rim + (_rng.randf_range(-0.012, 0.004) if i % 2 == 0 else 0.018 + width * 0.08), sin(angle) * reach))
		var number := _rng.randf()
		for i in points:
			var a := edge[i]
			var b := edge[(i + 1) % points]
			_face(_leaves, top, a, b, Vector3(0.0, rim - 0.1, 0.0), number, Vector3(0.0, 1.0, 1.0))
			_face(_leaves, under, a, b, top, number, Vector3(0.0, 1.0, 1.0))


## A tall bare trunk with flat clumps of needles on the upper branches.
func _pine(variant: int) -> void:
	_crown = Vector3(0.0, 0.74, 0.0)
	_crown_size = 0.3
	var lean := Vector3(_rng.randf_range(-0.05, 0.05), 0.0, _rng.randf_range(-0.05, 0.05))
	var top := Vector3(0.0, 0.9, 0.0) + lean * 0.9
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.3, 0.0) + lean, Vector3(0.0, 0.65, 0.0) + lean * 0.4, top]),
		PackedFloat32Array([0.02, 0.015, 0.01, 0.004]), 6)
	var count := 7 + variant
	for i in count:
		var t := float(i) / (count - 1)
		var from := Vector3(0.0, lerpf(0.46, 0.84, t), 0.0) + lean * 0.5
		var angle := i * 2.4 + _rng.randf_range(-0.4, 0.4)
		var length: float = [0.23, 0.18, 0.2][variant] * (1.0 - 0.6 * t * t) * _rng.randf_range(0.75, 1.1)
		var at := from + Vector3(cos(angle), 0.22 + 0.3 * t, sin(angle)) * length
		_branch(PackedVector3Array([from, from.lerp(at, 0.5) + _any(0.012), at]), PackedFloat32Array([0.008, 0.005, 0.002]), 4, 0.1, 1.0)
		_lump(at + Vector3.UP * 0.015, _rng.randf_range(0.1, 0.135) * (1.15 - 0.4 * t), Vector3(1.15, 0.5, 1.15), 1, 0.24)
	_lump(top + Vector3.UP * 0.02, 0.1, Vector3(1.0, 0.7, 1.0), 1, 0.24)


## A trunk that forks into strong branches, each with a lump of leaves at its end, and one on top.
## `first`: height of the lowest branch; `spread`: how far out they reach; `leaf`: size of a lump.
func _broadleaf(radius: float, first: float, spread: float, lumps: int, leaf: float, shape: Vector3, high: float) -> void:
	_crown = Vector3(0.0, 0.6, 0.0)
	_crown_size = 0.36
	var lean := Vector3(_rng.randf_range(-0.05, 0.05), 0.0, _rng.randf_range(-0.05, 0.05))
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.1, 0.0) + lean * 0.3, Vector3(0.0, 0.42, 0.0) + lean, Vector3(0.0, 0.72, 0.0) - lean * 0.6]),
		PackedFloat32Array([radius * 1.6, radius, radius * 0.75, radius * 0.25]), 6)
	for i in lumps:
		var t := float(i) / (lumps - 1)
		var from := Vector3(0.0, lerpf(first, 0.62, t), 0.0) + lean * maxf(0.0, 1.0 - absf(lerpf(first, 0.62, t) - 0.42) * 3.0)
		var angle := i * 2.4 + _rng.randf_range(-0.35, 0.35)
		var reach := spread * (1.05 - 0.5 * t * t) * _rng.randf_range(0.85, 1.1)
		var at := Vector3(cos(angle) * reach, lerpf(first + 0.17, high - leaf * 0.55, t) + _rng.randf_range(-0.03, 0.03), sin(angle) * reach)
		_branch(PackedVector3Array([from, from.lerp(at, 0.5) + Vector3.DOWN * 0.02 + _any(0.02), at]), PackedFloat32Array([radius * 0.5, radius * 0.32, radius * 0.12]), 4, 0.0, 0.7)
		var size := leaf * _rng.randf_range(0.82, 1.12) * (1.0 - 0.12 * t)
		_lump(at, size, shape)
		_twigs(at, from, size, 4, radius * 0.14)
		# A smaller one beside it breaks up the outline.
		_lump(at + (Vector3(cos(angle + 0.9), _rng.randf_range(-0.5, 0.5), sin(angle + 0.9))) * size * 0.95, size * 0.5, shape, 0, 0.16)
	var crest := Vector3(0.0, high, 0.0) + _any(0.02)
	_lump(crest, minf(leaf * 0.95, (1.0 - high) / shape.y), shape)
	_twigs(crest, Vector3(0.0, 0.6, 0.0), leaf, 4, radius * 0.14)


## A slender white trunk with many small, upright lumps close to it.
func _birch(variant: int) -> void:
	_crown = Vector3(0.0, 0.62, 0.0)
	_crown_size = 0.32
	var lean := Vector3(_rng.randf_range(-0.06, 0.06), 0.0, _rng.randf_range(-0.06, 0.06))
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.35, 0.0) + lean, Vector3(0.0, 0.7, 0.0) - lean * 0.4, Vector3(0.0, 0.92, 0.0)]),
		PackedFloat32Array([0.016, 0.012, 0.007, 0.002]), 5)
	var count := 10 + variant * 2
	for i in count:
		var t := float(i) / (count - 1)
		var from := Vector3(0.0, lerpf(0.3, 0.82, t), 0.0) + lean * maxf(0.0, 1.0 - t * 1.6)
		var angle := i * 2.4 + _rng.randf_range(-0.4, 0.4)
		var reach := 0.15 * (1.05 - 0.75 * t) * _rng.randf_range(0.8, 1.2)
		var at := from + Vector3(cos(angle) * reach, reach * 0.75, sin(angle) * reach)
		at.y = minf(at.y, 0.9)
		_branch(PackedVector3Array([from, at]), PackedFloat32Array([0.005, 0.0015]), 3, 0.1, 0.9)
		var size := _rng.randf_range(0.072, 0.1) * (1.1 - 0.25 * t)
		_lump(at, size, Vector3(0.95, 1.25, 0.95), 1 if i % 2 == 0 else 0)
		_twigs(at, from, size, 2, 0.0025)
	_lump(Vector3(0.0, 0.92, 0.0), 0.07, Vector3(0.85, 1.15, 0.85), 0)


## Short, thick and bent every which way by wind and drought, with a few flat, hard crowns.
func _gnarly(variant: int) -> void:
	_crown = Vector3(0.0, 0.65, 0.0)
	_crown_size = 0.45
	var points := PackedVector3Array([Vector3.ZERO])
	for i in 4:
		points.append(points[i] + Vector3(_rng.randf_range(-0.15, 0.15), _rng.randf_range(0.1, 0.17), _rng.randf_range(-0.15, 0.15)))
	_branch(points, PackedFloat32Array([0.07, 0.046, 0.042, 0.034, 0.022]), 6)
	var limbs := 4 + variant % 3
	for i in limbs:
		var angle := i * 2.4 + _rng.randf_range(-0.5, 0.5)
		var line := PackedVector3Array([points[2 + i % 3]])
		var way := Vector3(cos(angle), _rng.randf_range(0.2, 0.9), sin(angle)).normalized()
		for s in 3:
			var next := line[s] + way * _rng.randf_range(0.1, 0.16)
			next.y = clampf(next.y, 0.2, 0.9)
			line.append(next)
			way = (way + _any(0.75)).normalized()
		_branch(line, PackedFloat32Array([0.024, 0.017, 0.011, 0.004]), 5, 0.0, 0.6)
		for s in 2:
			var end := line[3 - s] + (_any(1.0) + Vector3.UP * 0.5).normalized() * 0.12
			_branch(PackedVector3Array([line[3 - s], end]), PackedFloat32Array([0.007, 0.002]), 3, 0.6, 1.0)
		if i % 4 != 3:   # some limbs are dead
			_lump(line[3] + Vector3.UP * 0.02, _rng.randf_range(0.11, 0.16), Vector3(1.2, 0.45, 1.2), 1, 0.26)


## Eight quite different ones (forest.cpp: kCacti): columns with 0 to 5 arms, organ pipes, a prickly
## pear, barrels.
func _cactus(variant: int) -> void:
	_crown = Vector3(0.0, 0.2, 0.0)
	_crown_size = 0.6
	match variant:
		5:   # many columns from one foot
			for i in 8:
				var angle := i * 2.4 + _rng.randf_range(-0.3, 0.3)
				var out := Vector3(cos(angle), 0.0, sin(angle)) * (0.05 + 0.03 * i)
				var tall := 0.96 if i == 0 else _rng.randf_range(0.45, 0.9)
				_column(PackedVector3Array([out * 0.4, out * 0.9 + Vector3.UP * 0.12, out * 1.1 + Vector3.UP * (tall * 0.6), out * 1.15 + Vector3.UP * (tall - 0.035)]), _rng.randf_range(0.038, 0.05), 12)
		6:   # flat pads growing out of each other
			_pads(Vector3.ZERO, Vector3(0.1, 1.0, 0.0).normalized(), _rng.randf() * TAU, 0.2, 3)
			_pads(Vector3(0.08, 0.0, 0.06), Vector3(0.75, 1.0, 0.5).normalized(), _rng.randf() * TAU, 0.17, 1)
			_pads(Vector3(-0.08, 0.0, -0.03), Vector3(-0.8, 1.0, -0.3).normalized(), _rng.randf() * TAU, 0.17, 1)
		7:   # a big barrel and its young
			_barrel(Vector3.ZERO, 0.4, 1.0)
			_barrel(Vector3(0.52, 0.0, 0.18), 0.21, 0.5)
			_barrel(Vector3(-0.24, 0.0, 0.5), 0.15, 0.34)
		_:
			var arms: int = [0, 1, 2, 3, 5][variant]
			var radius := 0.058 - 0.002 * arms
			var lean := _any(0.03) * Vector3(1.0, 0.0, 1.0)
			_column(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.12, 0.0), Vector3(0.0, 0.5, 0.0) + lean, Vector3(0.0, 0.95, 0.0)]), radius, 14)
			var turn := _rng.randf() * TAU
			for i in arms:
				var angle := turn + i * (PI + 0.45 if arms < 4 else 2.4) + _rng.randf_range(-0.35, 0.35)
				var out := Vector3(cos(angle), 0.0, sin(angle))
				var y := _rng.randf_range(0.3, 0.56)
				var elbow := _rng.randf_range(0.11, 0.17)
				var tall := _rng.randf_range(0.12, 0.36)
				var thick := radius * _rng.randf_range(0.6, 0.74)
				var bend := PackedVector3Array([Vector3(0.0, y, 0.0), out * elbow * 0.75 + Vector3.UP * (y + 0.005), out * elbow + Vector3.UP * (y + 0.05),
					out * (elbow + 0.01) + Vector3.UP * minf(y + tall, 0.9)])
				_column(bend, thick, 12)
				if i == 1 and arms > 2:   # an arm of the arm
					var aside := out.cross(Vector3.UP)
					_column(PackedVector3Array([bend[2] + Vector3.UP * 0.05, bend[2] + aside * 0.07 + Vector3.UP * 0.08, bend[2] + aside * 0.08 + Vector3.UP * 0.2]), thick * 0.7, 10)


## A ribbed part of a cactus, even in width, with a blunt, cut-off end.
func _column(points: PackedVector3Array, radius: float, edges: int) -> void:
	var radii := PackedFloat32Array()
	radii.resize(points.size())
	radii.fill(radius)
	var end := points[-1]
	var along := (end - points[-2]).normalized()
	points.append(end + along * radius * 0.7)
	radii.append(radius * 0.62)
	points.append(end + along * radius * 0.86)
	radii.append(0.0001)
	_branch(points, radii, edges, 0.0, 0.0, 0.76)


func _barrel(at: Vector3, radius: float, tall: float) -> void:
	_branch(PackedVector3Array([at, at + Vector3.UP * tall * 0.3, at + Vector3.UP * tall * 0.72, at + Vector3.UP * tall * 0.95, at + Vector3.UP * tall]),
		PackedFloat32Array([radius * 0.75, radius, radius * 0.92, radius * 0.5, 0.0001]), 18, 0.0, 0.0, 0.8)


## A pad of a prickly pear: a thick plate with eight corners, and more on its upper edge.
func _pads(foot: Vector3, up: Vector3, turn: float, size: float, more: int) -> void:
	var across := up.cross(Vector3(cos(turn), 0.0, sin(turn))).normalized()
	var flat := across.cross(up).normalized()
	var middle := foot + up * size * 0.9
	var rim := PackedVector3Array()
	for i in 8:
		var angle := TAU * (i + 0.5) / 8.0
		rim.append(middle + across * cos(angle) * size * 0.72 * (1.0 + 0.12 * sin(angle)) + up * sin(angle) * size)
	for way: float in [-1.0, 1.0]:
		var face := middle + flat * way * size * 0.17
		for i in 8:
			_face(_wood, rim[i], rim[(i + 1) % 8], face, middle - flat * way * size, 0.0, Vector3.ZERO)
	if more <= 0:
		return
	for i in 3 if more > 1 else 2:
		var angle := PI * (0.25 + 0.5 * i / 2.0) + _rng.randf_range(-0.15, 0.15)
		var root := middle + across * cos(angle) * size * 0.68 + up * sin(angle) * size * 0.92
		var way := (up * 0.8 + across * cos(angle) * 0.9 + flat * _rng.randf_range(-0.35, 0.35)).normalized()
		if root.y + size * 1.6 < 1.0:
			_pads(root, way, turn + _rng.randf_range(-0.7, 0.7), size * _rng.randf_range(0.72, 0.9), more - 1)


## A bare trunk with a bend in it, and long fronds of pointed leaves that arch out of its top.
func _palm(variant: int) -> void:
	_crown = Vector3(0.0, 0.8, 0.0)
	_crown_size = 0.4
	_has_leaves = true
	var lean := 0.1 + 0.08 * variant
	var top := Vector3(lean, 0.82, 0.0)
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(lean * 0.15, 0.2, 0.0), Vector3(lean * 0.5, 0.5, 0.0), top]),
		PackedFloat32Array([0.032, 0.019, 0.016, 0.014]), 6)
	const FRONDS := 13
	const STEPS := 6
	for i in FRONDS:
		var angle := i * 2.4 + _rng.randf_range(-0.2, 0.2)
		var t := float(i) / (FRONDS - 1)
		var way := Vector3(cos(angle), lerpf(0.1, 1.1, t), sin(angle)).normalized()
		var length := _rng.randf_range(0.32, 0.42)
		var droop := lerpf(0.6, 0.85, t)
		var aside := way.cross(Vector3.UP).normalized()
		var number := _rng.randf()
		var spine := PackedVector3Array()
		for k in STEPS + 1:
			var s := float(k) / STEPS
			spine.append(top + way * length * s + Vector3.DOWN * droop * length * s * s)
		for k in STEPS:
			var s := (k + 0.5) / STEPS
			var reach := 0.11 * (0.45 + 1.4 * s * (1.15 - s)) if k > 0 else 0.03
			for hand: float in [-1.0, 1.0]:
				var tip := spine[k + 1] + (spine[k + 1] - spine[k]) * 0.6 + aside * hand * reach + Vector3.DOWN * reach * 0.55
				_face(_leaves, spine[k], spine[k + 1], tip, spine[k] - Vector3.UP, number, Vector3(s, s, s + 0.15))


## Lumps of leaves close to the ground, on a few stems.
func _bush(variant: int) -> void:
	_crown = Vector3(0.0, 0.35, 0.0)
	_crown_size = 0.55
	var lumps := 4 + variant
	for i in lumps:
		var angle := TAU * (i + _rng.randf_range(-0.25, 0.25)) / lumps
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var size := _rng.randf_range(0.2, 0.3)
		var at := out * _rng.randf_range(0.2, 0.36) + Vector3.UP * _rng.randf_range(0.26, 0.5)
		_branch(PackedVector3Array([out * 0.03, at]), PackedFloat32Array([0.016, 0.006]), 4, 0.0, 0.8)
		_lump(at, size, Vector3(1.0, 0.85, 1.0))
		_twigs(at, out * 0.03, size, 4, 0.006)
	_lump(Vector3(0.0, 0.68, 0.0), 0.28, Vector3(1.0, 0.95, 1.0))
	_twigs(Vector3(0.0, 0.6, 0.0), Vector3.ZERO, 0.4, 5, 0.008)


## Thick stems from one foot with bare twigs on them.
func _dry_bush() -> void:
	_crown = Vector3(0.0, 0.4, 0.0)
	_crown_size = 0.5
	const STEMS := 10
	for i in STEMS:
		var angle := TAU * (i + _rng.randf_range(-0.3, 0.3)) / STEMS
		var out := Vector3(cos(angle), _rng.randf_range(0.7, 2.2), sin(angle)).normalized()
		var length := _rng.randf_range(0.5, 0.85)
		var from := Vector3(cos(angle), 0.0, sin(angle)) * 0.03
		var middle := from + out * length * 0.5 + _any(0.05)
		var tip := from + out * length + _any(0.08)
		_branch(PackedVector3Array([from, middle, tip]), PackedFloat32Array([0.015, 0.009, 0.003]), 3, 0.0, 0.8)
		for k in 4:
			var start := middle.lerp(tip, 0.25 * k)
			var end := start + (out + _any(0.9)).normalized() * _rng.randf_range(0.16, 0.3)
			_branch(PackedVector3Array([start, end]), PackedFloat32Array([0.006, 0.0015]), 3, 0.5, 1.0)


## A tall, straight trunk on buttress roots, high limbs that spread into a wide, flat crown, and
## lianas hanging from them with a few leaves along them.
func _rainforest(variant: int) -> void:
	_crown = Vector3(0.0, 0.82, 0.0)
	_crown_size = 0.4
	var lean := Vector3(_rng.randf_range(-0.03, 0.03), 0.0, _rng.randf_range(-0.03, 0.03))
	var fork: float = [0.64, 0.7, 0.5, 0.58][variant]   # where the limbs begin
	var spread: float = [0.32, 0.27, 0.26, 0.2][variant]
	var top := Vector3(0.0, fork + 0.1, 0.0) + lean
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.08, 0.0), Vector3(0.0, fork * 0.55, 0.0) + lean * 0.5, top]),
		PackedFloat32Array([0.026, 0.019, 0.015, 0.01]), 6)
	# Buttress roots: fins that flare out from the foot, their edge curving in. Thick at the ground and
	# thinner along the edge, which is closed by a narrow face of its own, as their ends are.
	var fins := 4 + variant % 2
	for i in fins:
		var angle := TAU * (i + _rng.randf_range(-0.2, 0.2)) / fins
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var reach := _rng.randf_range(0.045, 0.065)
		var tall := _rng.randf_range(0.06, 0.09)
		var edge := PackedVector3Array([out * 0.016 + Vector3.UP * tall, out * (0.016 + reach * 0.3) + Vector3.UP * tall * 0.38,
			out * (0.016 + reach * 0.65) + Vector3.UP * tall * 0.12, out * (0.016 + reach) + Vector3.DOWN * 0.01])
		var aside := out.cross(Vector3.UP)
		var foot := PackedVector3Array()   # under each point of the edge, on the ground
		for point in edge:
			foot.append(Vector3(point.x, -0.01, point.z))
		var thick := PackedFloat32Array([0.0075, 0.0065, 0.005, 0.0025])   # half, at the ground
		var ridge := PackedFloat32Array([0.0035, 0.003, 0.0026, 0.0025])   # and along the edge
		var inside := out * (0.016 + reach * 0.35) + Vector3.UP * 0.005
		for k in edge.size() - 1:
			for way: float in [-1.0, 1.0]:
				var a := foot[k] + aside * thick[k] * way
				var b := foot[k + 1] + aside * thick[k + 1] * way
				var c := edge[k] + aside * ridge[k] * way
				var d := edge[k + 1] + aside * ridge[k + 1] * way
				var within := inside - aside * way * 0.05
				_face(_wood, a, c, b, within, 0.0, Vector3.ZERO, Vector3(0.0, 0.1, 0.05))
				_face(_wood, b, c, d, within, 0.0, Vector3.ZERO, Vector3(0.05, 0.1, 0.15))
			var side := aside * ridge[k]
			var next := aside * ridge[k + 1]
			_face(_wood, edge[k] - side, edge[k] + side, edge[k + 1] - next, inside + Vector3.DOWN * 0.1, 0.0, Vector3.ZERO, Vector3(0.0, 0.05, 0.0))
			_face(_wood, edge[k] + side, edge[k + 1] + next, edge[k + 1] - next, inside + Vector3.DOWN * 0.1, 0.0, Vector3.ZERO, Vector3(0.05, 0.05, 0.0))
	var ends: Array[Vector3] = []
	var limbs := 5 + variant % 3
	for i in limbs:
		var t := float(i) / (limbs - 1)
		var angle := i * 2.4 + _rng.randf_range(-0.3, 0.3)
		var from := Vector3(0.0, lerpf(fork - 0.04, fork + 0.08, t), 0.0) + lean
		var reach := spread * _rng.randf_range(0.75, 1.1)
		var at := Vector3(cos(angle) * reach, fork + _rng.randf_range(0.1, 0.18), sin(angle) * reach) + lean
		var bend := from.lerp(at, 0.5) + Vector3.UP * 0.02 + _any(0.012)
		_branch(PackedVector3Array([from, bend, at]), PackedFloat32Array([0.009, 0.006, 0.003]), 4, 0.0, 0.7)
		# Leaves all along the limb, so from above the crown hides it.
		var size := _rng.randf_range(0.13, 0.16)
		_lump(at + Vector3.UP * 0.01, size, Vector3(1.3, 0.6, 1.3), 1, 0.22)
		_lump(bend + Vector3.UP * 0.035, size * 0.75, Vector3(1.3, 0.6, 1.3), 0, 0.2)
		_lump(at + Vector3(cos(angle + 1.2), 0.3, sin(angle + 1.2)) * size * 0.9, size * 0.6, Vector3(1.3, 0.55, 1.3), 0, 0.18)
		ends.append(from.lerp(at, _rng.randf_range(0.45, 0.85)))
	_lump(top + Vector3.UP * 0.08, 0.16, Vector3(1.3, 0.55, 1.3), 1, 0.2)
	# Lianas: some hang in a loop between two limbs, the rest down from one, leafy along the way.
	var vines: int = [4, 3, 4, 6][variant]
	for i in vines:
		var from := ends[i % ends.size()] + _any(0.03) * Vector3(1.0, 0.0, 1.0)
		var line := PackedVector3Array([from])
		if i % 2 == 1 and ends.size() > 1:
			var to := ends[(i + 2) % ends.size()]
			var sag := _rng.randf_range(0.1, 0.22)
			for k in range(1, 6):
				var t := k / 5.0
				line.append(from.lerp(to, t) + Vector3.DOWN * sag * 4.0 * t * (1.0 - t))
		else:
			var length := _rng.randf_range(0.2, 0.5)
			var swing := Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)) * 0.02
			for k in range(1, 5):
				var t := k / 4.0
				var point := from + Vector3.DOWN * length * t + swing * sin(t * PI) + _any(0.006) * Vector3(1.0, 0.0, 1.0)
				point.y = maxf(point.y, 0.06)
				line.append(point)
		var radii := PackedFloat32Array()
		for k in line.size():
			radii.append(0.0022)
		_branch(line, radii, 3, 0.9, 1.0)
		for k in range(1, line.size()):
			if _rng.randf() < 0.7:
				_lump(line[k] + _any(0.008), _rng.randf_range(0.018, 0.032), Vector3(0.9, 1.4, 0.9), 0, 0.3)


## Fronds that arch out from one foot, close to the ground.
func _fern(variant: int) -> void:
	_crown = Vector3(0.0, 0.3, 0.0)
	_crown_size = 0.6
	_has_leaves = true
	var fronds := 9 + variant * 2
	const STEPS := 5
	for i in fronds:
		var t := float(i) / (fronds - 1)
		var angle := i * 2.4 + _rng.randf_range(-0.2, 0.2)
		var way := Vector3(cos(angle), lerpf(1.0, 3.5, t), sin(angle)).normalized()
		var length := _rng.randf_range(0.75, 1.0)
		var droop := lerpf(0.9, 0.35, t)
		var aside := way.cross(Vector3.UP).normalized()
		var number := _rng.randf()
		var spine := PackedVector3Array()
		for k in STEPS + 1:
			var s := float(k) / STEPS
			var point := Vector3.UP * 0.02 + way * length * s + Vector3.DOWN * droop * length * s * s
			point.y = maxf(point.y, 0.02)
			spine.append(point)
		for k in STEPS:
			var s := (k + 0.5) / STEPS
			var reach := 0.14 * (0.4 + 1.5 * s * (1.1 - s))
			for hand: float in [-1.0, 1.0]:
				var tip := spine[k + 1] + (spine[k + 1] - spine[k]) * 0.4 + aside * hand * reach + Vector3.DOWN * reach * 0.3
				_face(_leaves, spine[k], spine[k + 1], tip, spine[k] - Vector3.UP, number, Vector3(s, s, s + 0.15))


## Broad leaves on stalks from one foot: one kind low and spreading, the other tall and upright.
func _jungle(variant: int) -> void:
	_crown = Vector3(0.0, 0.35, 0.0)
	_crown_size = 0.55
	_has_leaves = true
	var count: int = [15, 11][variant]
	for i in count:
		var t := float(i) / (count - 1)   # the outer ones first
		var angle := i * 2.4 + _rng.randf_range(-0.3, 0.3)
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var rise := lerpf(0.5, 2.2, t) if variant == 0 else lerpf(1.3, 5.0, t)
		var way := (out + Vector3.UP * rise).normalized()
		var stalk := _rng.randf_range(0.2, 0.34) if variant == 0 else _rng.randf_range(0.22, 0.4) * lerpf(0.75, 1.15, t)
		var length := _rng.randf_range(0.36, 0.48) if variant == 0 else _rng.randf_range(0.46, 0.6)
		var wide := length * (0.3 if variant == 0 else 0.2)
		var from := out * 0.02
		var foot := from + way * stalk
		_branch(PackedVector3Array([from, foot]), PackedFloat32Array([0.012, 0.006]), 3, 0.0, 0.5)
		var aside := way.cross(Vector3.UP).normalized()
		var number := _rng.randf()
		# Folded along the middle, wide near the stalk, bending over to a point.
		var spine := PackedVector3Array()
		var reach := PackedFloat32Array([0.15, 0.95, 0.8, 0.0])
		for k in 4:
			var s := k / 3.0
			spine.append(foot + way * length * s + (out * 0.25 + Vector3.DOWN * lerpf(0.55, 0.3, t)) * length * s * s)
		for k in 3:
			for hand: float in [-1.0, 1.0]:
				var a := spine[k] + aside * hand * wide * reach[k] + Vector3.UP * wide * 0.3 * reach[k]
				var b := spine[k + 1] + aside * hand * wide * reach[k + 1] + Vector3.UP * wide * 0.3 * reach[k + 1]
				var bend := Vector3(0.4 + 0.2 * k, 0.6 + 0.2 * k, 0.4 + 0.2 * k)
				_face(_leaves, spine[k], spine[k + 1], a, spine[k] - Vector3.UP, number, bend)
				if k < 2:
					_face(_leaves, a, spine[k + 1], b, spine[k] - Vector3.UP, number, bend)


## Dead wood (forest.h: kFallenTrunk and the rest, in that order), bare and broken off.
func _dead(variant: int) -> void:
	_crown = Vector3(0.0, 0.0, 0.0)
	_crown_size = 0.4
	match variant:
		0:   # lying along x, one unit long, sunk a little into the ground
			var thick := 0.028
			var y := thick * 0.75
			_branch(PackedVector3Array([Vector3(-0.508, y, 0.0), Vector3(-0.5, y, 0.0), Vector3(-0.2, y, 0.012), Vector3(0.15, y + 0.003, -0.004), Vector3(0.49, y - 0.004, 0.01), Vector3(0.5, y - 0.004, 0.01)]),
				PackedFloat32Array([0.0001, thick * 1.12, thick, thick * 0.92, thick * 0.7, 0.0001]), 7)
			for i in 4:   # stubs of its branches
				var x := lerpf(-0.15, 0.42, i / 3.0) + _rng.randf_range(-0.05, 0.05)
				var angle := _rng.randf_range(0.25, PI - 0.25)
				var way := Vector3(_rng.randf_range(0.2, 0.7), sin(angle), cos(angle)).normalized()
				var from := Vector3(x, y, 0.004)
				var end := from + way * _rng.randf_range(0.06, 0.13)
				_branch(PackedVector3Array([from, end, end + way * 0.002]), PackedFloat32Array([0.009, 0.0055, 0.0001]), 4)
		1:   # still standing, its top broken off
			var lean := Vector3(_rng.randf_range(-0.06, 0.06), 0.0, _rng.randf_range(-0.06, 0.06))
			_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.08, 0.0), Vector3(0.0, 0.5, 0.0) + lean, Vector3(0.0, 0.86, 0.0) + lean * 1.4, Vector3(0.012, 1.0, 0.006) + lean * 1.5]),
				PackedFloat32Array([0.042, 0.03, 0.024, 0.017, 0.0005]), 7)
			for i in 5:
				var y := lerpf(0.36, 0.84, i / 4.0)
				var from := Vector3(0.0, y, 0.0) + lean * y * 1.5
				var angle := i * 2.4 + _rng.randf_range(-0.4, 0.4)
				var way := Vector3(cos(angle), _rng.randf_range(0.1, 0.8), sin(angle)).normalized()
				var middle := from + way * _rng.randf_range(0.07, 0.13)
				var end := middle + (way + _any(0.6)).normalized() * _rng.randf_range(0.04, 0.12)
				_branch(PackedVector3Array([from, middle, end]), PackedFloat32Array([0.009, 0.006, 0.0015]), 4)
		2:   # a fallen branch, forked, its twigs in the air
			var line := PackedVector3Array([Vector3(-0.5, 0.012, 0.0), Vector3(-0.15, 0.03, 0.04), Vector3(0.2, 0.035, -0.02), Vector3(0.5, 0.05, 0.05)])
			_branch(line, PackedFloat32Array([0.02, 0.016, 0.01, 0.002]), 5)
			for i in 7:
				var from := line[1 + i % 2].lerp(line[2 + i % 2], _rng.randf())
				var way := Vector3(_rng.randf_range(0.3, 1.0), _rng.randf_range(0.05, 0.8), 1.0 if i % 2 == 0 else -1.0).normalized()
				var end := from + way * _rng.randf_range(0.13, 0.3)
				_branch(PackedVector3Array([from, end]), PackedFloat32Array([0.007, 0.0015]), 3)
		3:   # an old, thick log, hardly any branches left on it
			_log(0.036, 9, 2)
		4:   # a stump, broken off unevenly, its roots spreading
			_branch(PackedVector3Array([Vector3(0.0, -0.1, 0.0), Vector3(0.0, 0.16, 0.0), Vector3(0.02, 0.55, 0.01), Vector3(0.03, 0.82, 0.0), Vector3(0.05, 0.84, 0.02)]),
				PackedFloat32Array([0.6, 0.42, 0.36, 0.34, 0.0005]), 8)
			for i in 5:   # splinters left standing round its edge
				var angle := i * 1.26 + _rng.randf_range(-0.4, 0.4)
				var foot := Vector3(cos(angle) * 0.25, 0.74, sin(angle) * 0.25)
				_branch(PackedVector3Array([foot, foot + Vector3(cos(angle) * 0.03, _rng.randf_range(0.12, 0.3), sin(angle) * 0.03)]), PackedFloat32Array([0.09, 0.004]), 4)
			for i in 5:
				var angle := i * 1.26 + 0.5 + _rng.randf_range(-0.3, 0.3)
				var way := Vector3(cos(angle), 0.0, sin(angle))
				_branch(PackedVector3Array([way * 0.25 + Vector3.UP * 0.22, way * 0.62 + Vector3.UP * 0.04, way * _rng.randf_range(0.8, 1.1) - Vector3.UP * 0.1]),
					PackedFloat32Array([0.15, 0.1, 0.03]), 4)
		5:   # a short piece, broken at both ends
			_log(0.06, 7, 1)
			for end: float in [-1.0, 1.0]:
				for i in 3:
					var angle := i * 2.1 + end + _rng.randf_range(-0.3, 0.3)
					var from := Vector3(end * 0.47, 0.045 + cos(angle) * 0.035, sin(angle) * 0.035)
					_branch(PackedVector3Array([from, from + Vector3(end * _rng.randf_range(0.06, 0.13), 0.0, 0.0)]), PackedFloat32Array([0.022, 0.001]), 4)
		6:   # torn out by the wind, its roots in the air
			_log(0.03, 7, 6)
			var foot := Vector3(-0.49, 0.03, 0.0)
			for i in 9:
				var angle := i * 0.7 + _rng.randf_range(-0.2, 0.2)
				var way := Vector3(0.0, sin(angle), cos(angle))
				if way.y < -0.35:
					way.y = -0.35
				var middle := foot + way * _rng.randf_range(0.05, 0.075) + Vector3(-0.012, 0.0, 0.0)
				var end := middle + (way + Vector3(_rng.randf_range(-0.7, 0.1), _rng.randf_range(-0.3, 0.3), _rng.randf_range(-0.3, 0.3))).normalized() * _rng.randf_range(0.04, 0.085)
				_branch(PackedVector3Array([foot, middle, end]), PackedFloat32Array([0.02, 0.012, 0.0015]), 4)


## A trunk along x, one unit long, sunk a little into the ground, with stubs of branches.
func _log(thick: float, sides: int, stubs: int) -> void:
	var y := thick * 0.75
	_branch(PackedVector3Array([Vector3(-0.505, y, 0.0), Vector3(-0.495, y, 0.0), Vector3(-0.2, y, 0.01), Vector3(0.15, y + 0.003, -0.006), Vector3(0.49, y - 0.003, 0.008), Vector3(0.5, y - 0.003, 0.008)]),
		PackedFloat32Array([0.0001, thick * 1.1, thick, thick * 0.95, thick * 0.78, 0.0001]), sides)
	for i in stubs:
		var from := Vector3(_rng.randf_range(-0.2, 0.44), y, 0.0)
		var angle := _rng.randf_range(0.25, PI - 0.25)
		var way := Vector3(_rng.randf_range(0.2, 0.7), sin(angle), cos(angle)).normalized()
		var end := from + way * (thick + _rng.randf_range(0.02, 0.09))
		_branch(PackedVector3Array([from, end, end + way * 0.002]), PackedFloat32Array([thick * 0.3, thick * 0.18, 0.0001]), 4)
