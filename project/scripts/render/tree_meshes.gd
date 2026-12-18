class_name TreeMeshes
extends RefCounted
## Models of trees and bushes, grown by rule: two of each kind (src/core/worldgen/forest.h:
## TreeKind). Each is one unit tall and stands on the origin; its wood and its leaves are separate
## surfaces. What the shader (tree.gdshader) reads: UV = place on the leaf picture, or around the
## branch; UV2 = how far out on its branch, height; COLOR = light inside the crown, a number per
## cluster of leaves.

enum Kind { SPRUCE, PINE, OAK, BIRCH, MAPLE, GNARLY, CACTUS, BUSH, DRY_BUSH, PALM }
enum Leaf { BROAD, SMALL, NEEDLES, FROND }   # LeafPicture in forest.h

const VARIANTS := 2

var _wood := SurfaceTool.new()
var _leaves := SurfaceTool.new()
var _has_leaves := false
var _rng := RandomNumberGenerator.new()
var _crown := Vector3(0.0, 0.6, 0.0)   # leaves are lit as part of a ball around this
var _crown_size := 0.45


static func create(kind: Kind, variant: int) -> ArrayMesh:
	return new()._grow(kind, variant)


static func is_bush(kind: Kind) -> bool:
	return kind == Kind.BUSH or kind == Kind.DRY_BUSH


func _grow(kind: Kind, variant: int) -> ArrayMesh:
	_rng.seed = 7100 + kind * 10 + variant
	_wood.begin(Mesh.PRIMITIVE_TRIANGLES)
	_leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	match kind:
		Kind.SPRUCE: _spruce(variant)
		Kind.PINE: _pine(variant)
		Kind.OAK: _broadleaf(0.032, 0.24, 9, 0.42, 0.55, 0.19, Leaf.BROAD, 5 + variant)
		Kind.BIRCH: _broadleaf(0.014, 0.3, 11, 0.25, 0.95, 0.135, Leaf.SMALL, 5)
		Kind.MAPLE: _broadleaf(0.024, 0.2, 10, 0.34, 0.8, 0.17, Leaf.BROAD, 5 + variant)
		Kind.GNARLY: _gnarly()
		Kind.CACTUS: _cactus(variant)
		Kind.BUSH: _bush(true)
		Kind.DRY_BUSH: _bush(false)
		Kind.PALM: _palm(variant)
	var bush := is_bush(kind)
	_wood.set_material(MaterialLibrary.get_material(&"bush_wood" if bush else &"tree_wood"))
	var mesh := _wood.commit()
	if _has_leaves:
		_leaves.set_material(MaterialLibrary.get_material(&"bush_leaves" if bush else &"tree_leaves"))
		_leaves.commit(mesh)
	return mesh


# ------------------------------------------------------------------ parts

## A branch along a line of points, `radii` at each, with `sides` sides.
func _branch(points: PackedVector3Array, radii: PackedFloat32Array, sides: int, out_from := 0.0, out_to := 0.0) -> void:
	var rings: Array[PackedVector3Array] = []
	var normals: Array[PackedVector3Array] = []
	var side := Vector3.ZERO
	for i in points.size():
		var along := (points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]).normalized()
		if side == Vector3.ZERO:
			side = along.cross(Vector3.FORWARD if absf(along.z) < 0.9 else Vector3.RIGHT)
		side = (side - along * side.dot(along)).normalized()   # carried along, so it never twists
		var other := along.cross(side)
		var ring := PackedVector3Array()
		var normal := PackedVector3Array()
		for s in sides + 1:
			var angle := TAU * s / sides
			var out := side * cos(angle) + other * sin(angle)
			normal.append(out)
			ring.append(points[i] + out * radii[i])
		rings.append(ring)
		normals.append(normal)
	for i in points.size() - 1:
		for s in sides:
			for corner: Vector2i in [Vector2i(i, s), Vector2i(i + 1, s), Vector2i(i, s + 1), Vector2i(i, s + 1), Vector2i(i + 1, s), Vector2i(i + 1, s + 1)]:
				var p := rings[corner.x][corner.y]
				var t := float(corner.x) / (points.size() - 1)
				_wood.set_normal(normals[corner.x][corner.y])
				_wood.set_uv(Vector2(float(corner.y) / sides, t))
				_wood.set_uv2(Vector2(lerpf(out_from, out_to, t), clampf(p.y, 0.0, 1.0)))
				_wood.set_color(Color(_light_at(p), 0.0, 0.0))
				_wood.add_vertex(p)


## How much light gets to a point of the crown: little near its middle and low down.
func _light_at(p: Vector3) -> float:
	var from := (p - _crown) / _crown_size
	return clampf(0.3 + 0.6 * from.length() + 0.35 * from.y, 0.12, 1.0)


func _leaf_corner(p: Vector3, uv: Vector2, picture: Leaf, number: float, out: float) -> void:
	_leaves.set_normal((p - _crown + Vector3.UP * _crown_size * 0.35).normalized())
	_leaves.set_uv(Vector2((picture + clampf(uv.x, 0.004, 0.996)) / 4.0, uv.y))
	_leaves.set_uv2(Vector2(out, clampf(p.y, 0.0, 1.0)))
	_leaves.set_color(Color(_light_at(p), number, 0.0))
	_leaves.add_vertex(p)


## A cluster of leaves: one flat card, turned at random but mostly facing out and up.
func _cluster(at: Vector3, size: float, picture: Leaf) -> void:
	_has_leaves = true
	var facing := ((at - _crown).normalized() + Vector3(0.0, 0.5, 0.0) + _any(0.95)).normalized()
	var right := facing.cross(Vector3(_rng.randf_range(-1, 1), 1.0, _rng.randf_range(-1, 1))).normalized() * size * 0.5
	var up := right.cross(facing).normalized() * size * 0.5
	var number := _rng.randf()
	for corner: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1)]:
		_leaf_corner(at + right * (corner.x * 2.0 - 1.0) - up * (corner.y * 2.0 - 1.0), corner, picture, number, 1.0)


## A long branch of needles, folded along its middle like a roof and hanging down toward its end.
func _frond(from: Vector3, direction: Vector3, length: float, width: float, droop: float) -> void:
	_has_leaves = true
	var number := _rng.randf()
	var aside := direction.cross(Vector3.UP).normalized() * width * 0.5
	var edge := Vector3.DOWN * width * 0.22
	const STEPS := 2
	var spine := PackedVector3Array()
	for i in STEPS + 1:
		var t := float(i) / STEPS
		spine.append(from + direction * length * t + Vector3.DOWN * droop * length * t * t)
	for way: float in [-1.0, 1.0]:
		var v := 0.5 + 0.5 * way
		for i in STEPS:
			var a := spine[i]
			var b := spine[i + 1]
			var c := a + aside * way + edge
			var d := b + aside * way + edge
			var u0 := float(i) / STEPS
			var u1 := float(i + 1) / STEPS
			for corner: Array in [[a, u0, 0.5], [b, u1, 0.5], [c, u0, v], [c, u0, v], [b, u1, 0.5], [d, u1, v]]:
				_leaf_corner(corner[0], Vector2(corner[1], corner[2]), Leaf.FROND, number, corner[1])


func _any(amount: float) -> Vector3:
	return Vector3(_rng.randf_range(-amount, amount), _rng.randf_range(-amount, amount), _rng.randf_range(-amount, amount))


# ------------------------------------------------------------------ kinds

## A straight trunk with rings of drooping branches, shorter toward the top.
func _spruce(variant: int) -> void:
	_crown = Vector3(0.0, 0.4, 0.0)
	_crown_size = 0.5
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.004, 0.5, 0.0), Vector3(0.0, 0.985, 0.0)]), PackedFloat32Array([0.018, 0.011, 0.002]), 6)
	var spread := 0.27 if variant == 0 else 0.2
	const RINGS := 17
	for ring in RINGS:
		var t := float(ring) / (RINGS - 1)
		var y := lerpf(0.1, 0.95, pow(t, 0.92))
		var length := spread * pow(1.0 - t, 0.8) + 0.035
		var count := 7 if t < 0.5 else (6 if t < 0.8 else 4)
		var turn := _rng.randf() * TAU
		for i in count:
			var angle := turn + TAU * (i + _rng.randf_range(-0.25, 0.25)) / count
			var direction := Vector3(cos(angle), lerpf(-0.18, 0.55, t * t), sin(angle)).normalized()
			_frond(Vector3(0.0, y + _rng.randf_range(-0.015, 0.015), 0.0), direction, length * _rng.randf_range(0.8, 1.12), length * 0.75 + 0.02, 0.35)
	_frond(Vector3(0.0, 0.94, 0.0), Vector3(0.05, 1.0, 0.0).normalized(), 0.06, 0.03, 0.0)


## A tall bare trunk with tufts of needles on the upper branches.
func _pine(variant: int) -> void:
	_crown = Vector3(0.0, 0.72, 0.0)
	_crown_size = 0.32
	var lean := Vector3(_rng.randf_range(-0.04, 0.04), 0.0, _rng.randf_range(-0.04, 0.04))
	var top := Vector3(0.0, 0.94, 0.0) + lean * 0.9
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.3, 0.0) + lean, Vector3(0.0, 0.65, 0.0) + lean * 0.4, top]),
		PackedFloat32Array([0.019, 0.015, 0.01, 0.003]), 6)
	var count := 15 + variant * 4
	for i in count:
		var t := float(i) / (count - 1)
		var from := Vector3(0.0, lerpf(0.46, 0.92, t), 0.0) + lean * 0.5
		var angle := i * 2.4 + _rng.randf_range(-0.4, 0.4)
		var length := (0.26 if variant == 0 else 0.21) * (1.0 - 0.65 * t * t) * _rng.randf_range(0.7, 1.1)
		var out := Vector3(cos(angle), 0.25 + 0.4 * t, sin(angle)) * length
		_branch(PackedVector3Array([from, from + out * 0.55 + _any(0.01), from + out]), PackedFloat32Array([0.006, 0.004, 0.0015]), 4, 0.1, 1.0)
		for k in 4:
			_cluster(from + out * (0.55 + 0.16 * k) + _any(0.035), _rng.randf_range(0.12, 0.165), Leaf.NEEDLES)
	for k in 3:
		_cluster(top + _any(0.03), 0.12, Leaf.NEEDLES)


## A trunk that forks into branches, twigs on those, leaves around their ends. `first`: height of
## the lowest branch; `rise`: how steeply they climb; `leaf`: size of a cluster of leaves.
func _broadleaf(radius: float, first: float, branches: int, spread: float, rise: float, leaf: float, picture: Leaf, sides: int) -> void:
	_crown = Vector3(0.0, 0.62, 0.0)
	_crown_size = maxf(spread, 0.33)
	var lean := Vector3(_rng.randf_range(-0.05, 0.05), 0.0, _rng.randf_range(-0.05, 0.05))
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.16, 0.0) + lean * 0.5, Vector3(0.0, 0.42, 0.0) + lean,
			Vector3(0.0, 0.68, 0.0) - lean * 0.6, Vector3(0.0, 0.88, 0.0) + lean * 0.3]),
		PackedFloat32Array([radius * 1.35, radius, radius * 0.75, radius * 0.42, radius * 0.12]), sides)
	for i in branches:
		var t := float(i) / (branches - 1)
		var y := lerpf(first, 0.8, t)
		var from := Vector3(0.0, y, 0.0) + lean * maxf(0.0, 1.0 - absf(y - 0.42) * 3.0)
		var angle := i * 2.4 + _rng.randf_range(-0.3, 0.3)
		var length := spread * (0.75 + 0.5 * sin(PI * minf(t + 0.25, 1.0))) * _rng.randf_range(0.8, 1.1)
		var out := Vector3(cos(angle), rise * (0.6 + 0.8 * t), sin(angle)).normalized() * length
		out.y = minf(out.y, 0.93 - from.y)
		var middle := from + out * 0.5 + Vector3.DOWN * length * 0.06 + _any(0.02)
		var tip := from + out
		_branch(PackedVector3Array([from, middle, tip]), PackedFloat32Array([radius * 0.45, radius * 0.28, radius * 0.08]), 4, 0.0, 0.8)
		_cluster(tip + _any(0.02), leaf * _rng.randf_range(0.95, 1.2), picture)
		for k in 4:
			var start := from.lerp(middle, 0.7) if k < 2 else middle.lerp(tip, 0.45)
			var end := start + (out.normalized() + _any(0.95)).normalized() * spread * _rng.randf_range(0.3, 0.5)
			end.y = clampf(end.y, first, 0.95)
			_branch(PackedVector3Array([start, end]), PackedFloat32Array([radius * 0.16, radius * 0.05]), 3, 0.4, 1.0)
			_cluster(end, leaf * _rng.randf_range(0.85, 1.2), picture)
			_cluster(end + _any(leaf * 0.5), leaf * _rng.randf_range(0.8, 1.1), picture)
			_cluster(start.lerp(end, 0.5) + _any(leaf * 0.45), leaf * _rng.randf_range(0.7, 1.0), picture)
	for k in 5:
		_cluster(Vector3(0.0, 0.9, 0.0) + _any(0.06), leaf, picture)


## Short, thick and bent every which way by wind and drought, with a few hard leaves.
func _gnarly() -> void:
	_crown = Vector3(0.0, 0.65, 0.0)
	_crown_size = 0.45
	var points := PackedVector3Array([Vector3.ZERO])
	for i in 4:
		points.append(points[i] + Vector3(_rng.randf_range(-0.14, 0.14), _rng.randf_range(0.1, 0.17), _rng.randf_range(-0.14, 0.14)))
	_branch(points, PackedFloat32Array([0.06, 0.046, 0.04, 0.034, 0.022]), 6)
	for i in 6:
		var angle := i * 2.4 + _rng.randf_range(-0.5, 0.5)
		var line := PackedVector3Array([points[2 + i % 3]])
		var way := Vector3(cos(angle), _rng.randf_range(0.2, 0.9), sin(angle)).normalized()
		for s in 3:
			var next := line[s] + way * _rng.randf_range(0.1, 0.16)
			next.y = minf(next.y, 0.94)
			line.append(next)
			way = (way + _any(0.75)).normalized()
		_branch(line, PackedFloat32Array([0.022, 0.016, 0.01, 0.004]), 5, 0.0, 0.6)
		for s in 2:
			var end := line[3 - s] + (_any(1.0) + Vector3.UP * 0.5).normalized() * 0.12
			_branch(PackedVector3Array([line[3 - s], end]), PackedFloat32Array([0.006, 0.002]), 3, 0.6, 1.0)
			for k in 2:
				_cluster(end + _any(0.04), _rng.randf_range(0.12, 0.17), Leaf.SMALL)
		_cluster(line[3], 0.15, Leaf.SMALL)


## A ribbed column, usually with arms that bend up.
func _cactus(variant: int) -> void:
	_crown = Vector3(0.0, 0.2, 0.0)
	_crown_size = 0.6
	_column(PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.1, 0.0), Vector3(0.0, 0.5, 0.0), Vector3(0.0, 0.94, 0.0)]), 0.055)
	for i in (3 if variant == 0 else 1):
		var angle := i * 2.3 + _rng.randf_range(-0.4, 0.4)
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var y := _rng.randf_range(0.32, 0.5)
		var top := _rng.randf_range(0.7, 0.88)
		_column(PackedVector3Array([Vector3(0.0, y, 0.0), out * 0.1 + Vector3.UP * (y + 0.01), out * 0.16 + Vector3.UP * (y + 0.05),
			out * 0.175 + Vector3.UP * (y + 0.13), out * 0.18 + Vector3.UP * top]), 0.036)


## One of its parts: even in width, with a round end.
func _column(points: PackedVector3Array, radius: float) -> void:
	var radii := PackedFloat32Array()
	radii.resize(points.size())
	radii.fill(radius)
	var end := points[-1]
	var along := (end - points[-2]).normalized()
	for step: Vector2 in [Vector2(0.55, 0.85), Vector2(0.9, 0.5), Vector2(1.0, 0.02)]:
		points.append(end + along * radius * step.x)
		radii.append(radius * step.y)
	_branch(points, radii, 10)


## A bare trunk with a bend in it, and long fronds that arch out of its top.
func _palm(variant: int) -> void:
	_crown = Vector3(0.0, 0.8, 0.0)
	_crown_size = 0.4
	var lean := 0.1 + 0.08 * variant
	var top := Vector3(lean, 0.8, 0.0)
	_branch(PackedVector3Array([Vector3.ZERO, Vector3(lean * 0.15, 0.2, 0.0), Vector3(lean * 0.5, 0.5, 0.0), top]),
		PackedFloat32Array([0.03, 0.019, 0.016, 0.014]), 7)
	const FRONDS := 15
	for i in FRONDS:
		var angle := i * 2.4 + _rng.randf_range(-0.2, 0.2)
		var t := float(i) / (FRONDS - 1)
		var direction := Vector3(cos(angle), lerpf(0.05, 1.1, t), sin(angle)).normalized()
		_frond(top, direction, _rng.randf_range(0.34, 0.44), 0.2, lerpf(0.55, 0.85, t))


## Thick stems from one foot; twigs on them, with or without leaves.
func _bush(leafy: bool) -> void:
	_crown = Vector3(0.0, 0.4, 0.0)
	_crown_size = 0.5
	var stems := 9 if leafy else 12
	for i in stems:
		var angle := TAU * (i + _rng.randf_range(-0.3, 0.3)) / stems
		var out := Vector3(cos(angle), _rng.randf_range(0.7, 2.2), sin(angle)).normalized()
		var length := _rng.randf_range(0.5, 0.85)
		var from := Vector3(cos(angle), 0.0, sin(angle)) * 0.03
		var middle := from + out * length * 0.5 + _any(0.05)
		var tip := from + out * length + _any(0.08)
		_branch(PackedVector3Array([from, middle, tip]), PackedFloat32Array([0.014, 0.009, 0.003]), 3, 0.0, 0.8)
		for k in (2 if leafy else 4):
			var start := middle.lerp(tip, 0.25 * k)
			var end := start + (out + _any(0.9)).normalized() * _rng.randf_range(0.16, 0.3)
			_branch(PackedVector3Array([start, end]), PackedFloat32Array([0.006, 0.0015]), 3, 0.5, 1.0)
			if leafy:
				_cluster(end, _rng.randf_range(0.24, 0.32), Leaf.SMALL)
				_cluster(start + _any(0.1), _rng.randf_range(0.24, 0.32), Leaf.SMALL)
		if leafy:
			_cluster(tip, 0.28, Leaf.SMALL)
