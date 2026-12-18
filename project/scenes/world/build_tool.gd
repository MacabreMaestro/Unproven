class_name BuildTool
extends Node3D
## Places and removes blocks where the player looks.
## Its controls are in InputActions ("building" and "editing").
## Aiming at a block snaps the new one flush against the face you look at (same orientation),
## so structures stay tidy even after they've settled. Aiming at the ground snaps to a 1 m grid.

signal selection_changed(index: int)
signal build_mode_changed(enabled: bool)
## Short message for the player, e.g. what was undone.
signal notice(text: String)

const REACH := 7.0
const REPEAT_DELAY := 0.35      # seconds a button is held before it repeats
const REPEAT_INTERVAL := 0.14
const MAX_UNDO := 100

@export var physics_world: UnpPhysicsWorld
@export var blocks: BlockStore
@export var player: Player

var selected := 0
var build_mode := true
## Off while something else has the controls (photo mode).
var active := true:
	set(value):
		active = value
		if not value:
			_held = &""
## Feet of other players nearby: no block is put into them.
var others := PackedVector3Array()
var rotation_steps := 0   # quarter turns around Y for blocks placed on the ground

## Current aim: { valid: bool, position, rotation, hovered_block: int (-1 = none) }
var target := {}

var _ghost: MeshInstance3D
var _held: StringName = &""      # build_place / build_remove while held down, else empty
var _repeat_in := 0.0
## Newest last: { id } for a placed block, { id, type, transform } for a removed one.
var _history: Array[Dictionary] = []
var _undone: Array[Dictionary] = []   # same, for redo


func _ready() -> void:
	_ghost = MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * (BlockCatalog.SIZE + 0.02)
	_ghost.mesh = mesh
	_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost.visible = false
	add_child(_ghost)
	player.building = build_mode


func select(index: int) -> void:
	selected = wrapi(index, 0, BlockCatalog.count())
	selection_changed.emit(selected)


func set_build_mode(enabled: bool) -> void:
	build_mode = enabled
	player.building = enabled
	build_mode_changed.emit(enabled)


## Places the selected block at the current target. Returns the body id or -1.
func place_at_target() -> int:
	if not build_mode or not target.get("valid", false):
		return -1
	var id := blocks.place(selected, target.position, target.rotation)
	if id >= 0:
		_remember({"id": id})
	return id


## Removes the block being aimed at. Returns its id or -1.
func remove_at_target() -> int:
	var id: int = target.get("hovered_block", -1)
	if id >= 0 and blocks.has_block(id):
		_remember(_removal_step(id))
		blocks.remove(id)
		return id
	return -1


## Selects the kind of block being aimed at.
func pick_at_target() -> void:
	var type := blocks.type_index_of(int(target.get("hovered_block", -1)))
	if type >= 0:
		select(type)


## Takes back the last block placed or removed. Returns false if there was nothing to undo.
func undo() -> bool:
	return _move_step(_history, _undone, "Undo")


## Does again what undo took back.
func redo() -> bool:
	return _move_step(_undone, _history, "Redo")


## Reverses the newest step in `from` and adds the opposite step to `to`.
func _move_step(from: Array[Dictionary], to: Array[Dictionary], verb: String) -> bool:
	while not from.is_empty():
		var step: Dictionary = from.pop_back()
		if not step.has("type"):   # the block is there now: take it away
			if not blocks.has_block(step.id):
				continue   # it's gone already
			to.append(_removal_step(step.id))
			blocks.remove(step.id)
			notice.emit("%s: Block removed" % verb)
			return true
		var place: Transform3D = step.transform
		if not _is_free(place.origin):
			from.append(step)
			notice.emit("Can't %s: Something is in the way" % verb.to_lower())
			return false
		var id := blocks.place(step.type, place.origin, place.basis.get_rotation_quaternion())
		if id < 0:
			return false
		for other in _history + _undone:   # the block is back under a new id
			if other.id == step.id:
				other.id = id
		to.append({"id": id})
		notice.emit("%s: Block placed" % verb)
		return true
	notice.emit("Nothing to %s" % verb.to_lower())
	return false


## Forgets the undo steps (the blocks they refer to were replaced, e.g. by loading).
func clear_history() -> void:
	_history.clear()
	_undone.clear()


## The scene's origin moved (WorldView.origin_shifted).
func shift(move: Transform3D) -> void:
	for step in _history + _undone:
		if step.has("transform"):
			step.transform = move * (step.transform as Transform3D)


func _removal_step(id: int) -> Dictionary:
	return {"id": id, "type": blocks.type_index_of(id), "transform": blocks.get_transform_of(id)}


func _remember(step: Dictionary) -> void:
	_undone.clear()
	_history.append(step)
	if _history.size() > MAX_UNDO:
		_history.pop_front()


func _process(delta: float) -> void:
	if not build_mode or not active or Game.state != Game.State.IN_GAME or player == null:
		_ghost.visible = false
		_held = &""
		target = {}
		return
	update_target(player.eye_position(), player.look_direction())
	_repeat_held(delta)
	_ghost.visible = target.has("position")
	if _ghost.visible:
		_ghost.global_transform = Transform3D(Basis(target.rotation as Quaternion), target.position)
		_ghost.material_override = MaterialLibrary.ghost(target.valid)


## Repeats placing / removing while its button stays down.
func _repeat_held(delta: float) -> void:
	if _held.is_empty():
		return
	if not Input.is_action_pressed(_held):
		_held = &""
		return
	_repeat_in -= delta
	if _repeat_in > 0.0:
		return
	_repeat_in = REPEAT_INTERVAL
	var changed := place_at_target() if _held == &"build_place" else remove_at_target()
	if changed >= 0:   # aim again, so the preview never shows the old state
		update_target(player.eye_position(), player.look_direction())


func _hold(action: StringName) -> void:
	_held = action
	_repeat_in = REPEAT_DELAY


## Works out where a block would go when looking from `origin` along `direction`.
func update_target(origin: Vector3, direction: Vector3) -> void:
	target = {}
	var hit := physics_world.raycast(origin, origin + direction.normalized() * REACH)
	if not hit.hit:
		return
	var hit_id: int = hit.body_id
	var position: Vector3
	var rotation: Quaternion
	if blocks.has_block(hit_id):
		# Flush against the face we're looking at, in that block's own frame.
		var t := blocks.get_transform_of(hit_id)
		var local_normal := t.basis.orthonormalized().inverse() * (hit.normal as Vector3)
		var axis := _dominant_axis(local_normal)
		position = t.origin + t.basis.orthonormalized() * axis * BlockCatalog.SIZE
		rotation = t.basis.get_rotation_quaternion()
	else:
		# Ground: 1 m grid, rotated in quarter turns, resting on the highest corner.
		var p := physics_world.to_world(hit.position)
		var x := floorf(p[0]) + 0.5
		var z := floorf(p[2]) + 0.5
		position = physics_world.from_world(x, p[1], z)
		rotation = Quaternion(physics_world.get_upright(position)) * Quaternion(Vector3.UP, rotation_steps * PI * 0.5)
		position = physics_world.from_world(x, _ground_height_under(position, rotation) + BlockCatalog.SIZE * 0.5 + 0.01, z)
	target = {
		"valid": _is_free(position),
		"position": position,
		"rotation": rotation,
		"hovered_block": hit_id if blocks.has_block(hit_id) else -1,
	}


func _dominant_axis(v: Vector3) -> Vector3:
	var a := v.abs()
	if a.x >= a.y and a.x >= a.z:
		return Vector3(signf(v.x), 0, 0)
	if a.y >= a.z:
		return Vector3(0, signf(v.y), 0)
	return Vector3(0, 0, signf(v.z))


func _ground_height_under(center: Vector3, rotation: Quaternion) -> float:
	var highest := -INF
	for corner: Vector3 in [Vector3(-0.5, 0, -0.5), Vector3(0.5, 0, -0.5), Vector3(-0.5, 0, 0.5), Vector3(0.5, 0, 0.5), Vector3.ZERO]:
		var p := center + rotation * corner
		highest = maxf(highest, physics_world.get_ground_height(p))
	return highest


func _is_free(position: Vector3) -> bool:
	for p in blocks.positions():
		if p.distance_to(position) < BlockCatalog.SIZE * 0.9:
			return false
	for feet in PackedVector3Array([player.feet_position()]) + others:
		var from_feet := physics_world.get_upright(feet).inverse() * (position - feet)
		if Vector2(from_feet.x, from_feet.z).length() < 0.35 + 0.5 + 0.05 and from_feet.y > -0.5 and from_feet.y < 1.8 + 0.5:
			return false   # would trap the player
	return true


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME or not active:
		return
	if InputActions.triggered(event, &"build_toggle_mode"):
		set_build_mode(not build_mode)
	elif InputActions.triggered(event, &"build_rotate"):
		rotation_steps = (rotation_steps + 1) % 4
	elif InputActions.triggered(event, &"redo", true):
		redo()
	elif InputActions.triggered(event, &"undo", true):
		undo()
	elif build_mode and InputActions.triggered(event, &"build_place"):
		place_at_target()
		_hold(&"build_place")
	elif build_mode and InputActions.triggered(event, &"build_remove"):
		remove_at_target()
		_hold(&"build_remove")
	elif build_mode and InputActions.triggered(event, &"build_pick"):
		pick_at_target()
	elif InputActions.triggered(event, &"hotbar_next"):
		select(selected + 1)
	elif InputActions.triggered(event, &"hotbar_previous"):
		select(selected - 1)
	else:
		for i in BlockCatalog.count():
			if InputActions.triggered(event, StringName("hotbar_%d" % (i + 1))):
				select(i)
				return
		return
	get_viewport().set_input_as_handled()
