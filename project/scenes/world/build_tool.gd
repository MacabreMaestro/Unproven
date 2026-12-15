class_name BuildTool
extends Node3D
## Places and removes blocks where the player looks.
##   LMB place · RMB remove · R rotate · 1-4 / mouse wheel pick block · B build mode on/off
## Aiming at a block snaps the new one flush against the face you look at (same orientation),
## so structures stay tidy even after they've settled. Aiming at the ground snaps to a 1 m grid.

signal selection_changed(index: int)
signal build_mode_changed(enabled: bool)
signal block_placed(body_id: int)
signal block_removed(body_id: int)

const REACH := 7.0

@export var physics_world: UnpPhysicsWorld
@export var blocks: BlockStore
@export var player: Player

var terrain: UnpTerrain
var selected := 0
var build_mode := true
var rotation_steps := 0   # quarter turns around Y for blocks placed on the ground

## Current aim: { valid: bool, position, rotation, hovered_block: int (-1 = none) }
var target := {}

var _ghost: MeshInstance3D


func _ready() -> void:
	_ghost = MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * (BlockCatalog.SIZE + 0.02)
	_ghost.mesh = mesh
	_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost.visible = false
	add_child(_ghost)


func select(index: int) -> void:
	selected = wrapi(index, 0, BlockCatalog.count())
	selection_changed.emit(selected)


func set_build_mode(enabled: bool) -> void:
	build_mode = enabled
	build_mode_changed.emit(enabled)


## Places the selected block at the current target. Returns the body id or -1.
func place_at_target() -> int:
	if not build_mode or not target.get("valid", false):
		return -1
	var id := blocks.place(selected, target.position, target.rotation)
	if id >= 0:
		block_placed.emit(id)
	return id


## Removes the block being aimed at. Returns its id or -1.
func remove_at_target() -> int:
	var id: int = target.get("hovered_block", -1)
	if id >= 0 and blocks.has_block(id):
		blocks.remove(id)
		block_removed.emit(id)
		return id
	return -1


func _process(_delta: float) -> void:
	if not build_mode or Game.state != Game.State.IN_GAME or player == null:
		_ghost.visible = false
		target = {}
		return
	update_target(player.camera.global_position, player.look_direction())
	_ghost.visible = target.has("position")
	if _ghost.visible:
		_ghost.global_transform = Transform3D(Basis(target.rotation as Quaternion), target.position)
		_ghost.material_override = MaterialLibrary.ghost(target.valid)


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
		rotation = Quaternion(Vector3.UP, rotation_steps * PI * 0.5)
		var p: Vector3 = hit.position
		position = Vector3(floorf(p.x) + 0.5, 0.0, floorf(p.z) + 0.5)
		position.y = _ground_height_under(position, rotation) + BlockCatalog.SIZE * 0.5 + 0.01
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
	if terrain == null:
		return center.y
	var highest := -INF
	for corner: Vector3 in [Vector3(-0.5, 0, -0.5), Vector3(0.5, 0, -0.5), Vector3(-0.5, 0, 0.5), Vector3(0.5, 0, 0.5), Vector3.ZERO]:
		var p := center + rotation * corner
		highest = maxf(highest, terrain.get_height(p.x, p.z))
	return highest


func _is_free(position: Vector3) -> bool:
	for p in blocks.positions():
		if p.distance_to(position) < BlockCatalog.SIZE * 0.9:
			return false
	if player:
		var feet := player.feet_position()
		var horizontal := Vector2(position.x - feet.x, position.z - feet.z).length()
		if horizontal < 0.35 + 0.5 + 0.05 and position.y > feet.y - 0.5 and position.y < feet.y + 1.8 + 0.5:
			return false   # would trap the player
	return true


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME:
		return
	if event.is_action_pressed(&"build_toggle_mode"):
		set_build_mode(not build_mode)
	elif event.is_action_pressed(&"build_rotate"):
		rotation_steps = (rotation_steps + 1) % 4
	elif event.is_action_pressed(&"build_place"):
		place_at_target()
	elif event.is_action_pressed(&"build_cancel"):
		remove_at_target()
	else:
		for i in BlockCatalog.count():
			if event.is_action_pressed(StringName("hotbar_%d" % (i + 1))):
				select(i)
				return
		var wheel := event as InputEventMouseButton
		if wheel and wheel.pressed:
			if wheel.button_index == MOUSE_BUTTON_WHEEL_UP:
				select(selected - 1)
			elif wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				select(selected + 1)
