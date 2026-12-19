class_name Reach
extends Node
## What the character can use with their hands: things within an unseen sphere around their chest, a
## little wider than a human's reach. Look at one and press "use". Anything solid can be made usable
## with add(); the HUD names what is in reach.

const RADIUS := 1.6      # metres around the chest
const CHEST := 0.8       # share of the height of the eyes

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var hud: Hud

var _usable := {}        # body id -> [what "use" does, Callable]
var _aimed := -1         # body id, -1 = nothing


func add(body: int, does: String, use: Callable) -> void:
	_usable[body] = [does, use]


func forget(body: int) -> void:
	_usable.erase(body)
	if _aimed == body:
		_aimed = -1


## Body id of the usable thing in reach along a line of sight, or -1.
func find(eye: Vector3, direction: Vector3) -> int:
	if _usable.is_empty():
		return -1
	var chest := player.feet_position().lerp(player.eye_position(), CHEST)
	var hit := physics_world.raycast(eye, eye + direction.normalized() * RADIUS * 2.0)
	if not hit.hit or not _usable.has(hit.body_id) or chest.distance_to(hit.position) > RADIUS:
		return -1
	return hit.body_id


func use(body: int) -> void:
	if _usable.has(body):
		(_usable[body][1] as Callable).call()


func _physics_process(_delta: float) -> void:
	var free := player.active and Game.state == Game.State.IN_GAME
	_aimed = find(player.eye_position(), player.look_direction()) if free else -1
	hud.show_usable(_usable[_aimed][0] if _aimed >= 0 else "")


func _unhandled_input(event: InputEvent) -> void:
	if _aimed >= 0 and player.active and Game.state == Game.State.IN_GAME and not Game.is_transitioning() \
			and InputActions.triggered(event, &"use"):
		get_viewport().set_input_as_handled()
		use(_aimed)
