class_name Reach
extends Node
## What the character can use with their hands: things within an unseen sphere around their chest, a
## little wider than a human's reach. Look at one and press "use". Anything solid can be made usable
## with add(); the HUD names what is in reach.
##
## `does` is either the name of what "use" does, or a Callable that says it for a point on the body
## ("" = nothing there); `action` then is called with that point too. `detail`: a line or two more
## about it, shown under the name (DetailTip).

const RADIUS := 1.6      # metres around the chest
const CHEST := 0.8       # share of the height of the eyes

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var hud: Hud

var cast: Callable       # (from, to) -> a hit as UnpPhysicsWorld.raycast gives it; Vehicles.raycast, which also finds secondary bodies
## (eye, direction, nearest) -> [does, action, detail] of something rays don't find (ladders: Climb.aim)
## nearer than `nearest` metres, or [].
var also: Callable
var _also := []          # what `also` found last, if it is aimed at
var _nearest := INF      # metres to what the last look met first
var _usable := {}        # body id -> [does, use, detail]
var _aimed := -1         # body id, -1 = nothing
var _aimed_at := Vector3.ZERO


func add(body: int, action: Callable, does: Variant, detail := "") -> void:
	_usable[body] = [does, action, detail]


func _does(body: int) -> String:
	var does: Variant = _usable[body][0] if _usable.has(body) else ""
	return does.call(_aimed_at) if does is Callable else does


func forget(body: int) -> void:
	_usable.erase(body)
	if _aimed == body:
		_aimed = -1


## Body id of the usable thing in reach along a line of sight, or -1.
func find(eye: Vector3, direction: Vector3) -> int:
	if _usable.is_empty():
		return -1
	var chest := player.feet_position().lerp(player.eye_position(), CHEST)
	var to := eye + direction.normalized() * RADIUS * 2.0
	var hit: Dictionary = cast.call(eye, to) if cast.is_valid() else physics_world.raycast(eye, to)
	_nearest = float(hit.distance) if hit.hit else INF
	if not hit.hit or not _usable.has(hit.body_id) or chest.distance_to(hit.position) > RADIUS:
		return -1
	_aimed_at = hit.position
	return hit.body_id if not _does(hit.body_id).is_empty() else -1


func use(body: int) -> void:
	if _usable.has(body):
		var action: Callable = _usable[body][1]
		if _usable[body][0] is Callable:
			action.call(_aimed_at)
		else:
			action.call()


func _physics_process(_delta: float) -> void:
	var free := player.active and Game.state == Game.State.IN_GAME
	_nearest = INF
	_aimed = find(player.eye_position(), player.look_direction()) if free else -1
	_also = also.call(player.eye_position(), player.look_direction(), _nearest) if free and also.is_valid() else []
	if not _also.is_empty():
		_aimed = -1
		hud.show_usable(_also[0], _also[2])
		return
	hud.show_usable(_does(_aimed) if _aimed >= 0 else "", _usable[_aimed][2] if _aimed >= 0 else "")


func _unhandled_input(event: InputEvent) -> void:
	if (_aimed >= 0 or not _also.is_empty()) and player.active and Game.state == Game.State.IN_GAME and not Game.is_transitioning() \
			and InputActions.triggered(event, &"use"):
		get_viewport().set_input_as_handled()
		if not _also.is_empty():
			(_also[1] as Callable).call()
		else:
			use(_aimed)
