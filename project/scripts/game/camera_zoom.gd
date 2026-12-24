class_name CameraZoom
extends RefCounted
## Zooms a camera in and out smoothly by narrowing its field of view. Anything with a camera can
## own one: the player's eyes today; later a camera part, a screen showing what a camera sees, a
## telescope. Call update() every frame with whether zoom is wanted.
##
## WorldView only looks at the camera's field of view: it loads finer ground and objects for a
## zoomed camera and, while they come in, closes the view for a moment like a blink. So any camera
## zoomed this way gets that too.

## How quickly it zooms: the whole way takes 1 / SPEED seconds.
const SPEED := 5.0

## Field of view when not zoomed, and fully zoomed in (degrees, vertical).
var normal_fov := 75.0
var zoomed_fov := 20.0
## 0 = not zoomed, 1 = fully zoomed in.
var amount := 0.0


func _init(normal: float = 75.0, zoomed: float = 20.0) -> void:
	normal_fov = normal
	zoomed_fov = zoomed


## Moves towards zoomed in (`wanted`) or out and sets `camera`'s field of view.
## Returns true while it is still moving.
func update(camera: Camera3D, wanted: bool, delta: float) -> bool:
	return update_to(camera, 1.0 if wanted else 0.0, delta)


## The same towards part of the way in: `target` 0 (not zoomed) to 1 (fully zoomed in).
func update_to(camera: Camera3D, target: float, delta: float) -> bool:
	target = clampf(target, 0.0, 1.0)
	if amount == target:
		return false
	amount = move_toward(amount, target, delta * SPEED)
	apply(camera)
	return true


## Sets the field of view for the present amount, e.g. after normal_fov changed.
func apply(camera: Camera3D) -> void:
	if camera:
		camera.fov = fov()


func fov() -> float:
	return lerpf(normal_fov, zoomed_fov, smoothstep(0.0, 1.0, amount))


## How much larger things look than without zoom.
func magnification() -> float:
	return tan(deg_to_rad(normal_fov) * 0.5) / tan(deg_to_rad(fov()) * 0.5)
