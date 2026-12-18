class_name ColliderView
extends Node
## F3: shows only what physics works with, in flat colours, and nothing else. Blocks are boxes in
## their material's colour, the ground one colour on its own triangles (the same as its collision),
## the character a cylinder. Trees near something moving are their boxes. Grass, stones, the sea, clouds, rain, dust, lightning, prints, shadows,
## fog and screen effects are all off, so it is also a quick way to see what those cost.
##
## Later: vehicles and buildings add their collision shapes in set_on().

@export var view: WorldView
@export var blocks: BlockStore
@export var player: Player
@export var forests: Forests
@export var lighting: LightingRig
## Drawn only in the normal view: weather effects, lightning, prints...
@export var decorations: Array[Node] = []

var on := false


func toggle() -> void:
	set_on(not on)


func set_on(value: bool) -> void:
	if value == on:
		return
	on = value
	view.set_collider_view(on)
	blocks.set_collider_view(on)
	forests.set_collider_view(on)
	lighting.set_simple(on)
	for node in decorations:
		node.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
		if node is Node3D:
			(node as Node3D).visible = not on
	player.set_collider_view(on)
