class_name ColliderView
extends Node
## F3: shows only what physics works with, in flat colours, and nothing else. The ground is dark, and
## light in the squares that are solid at this moment: under what moves and where it is going. The
## character is a cylinder, trees and vehicle editors are boxes and buildings simple shapes while they are solid, icebergs and the
## roofs of sea caves their hulls while they are solid, vehicles the shapes they collide with
## (a little smaller than what one sees). Grass, stones, the sea, clouds, rain, dust, lightning,
## prints, shadows, fog and screen effects are all off, so it is also a quick way to see what those cost.

@export var view: WorldView
@export var player: Player
@export var editor_stations: EditorStations
@export var forests: Forests
@export var structures: Structures
@export var vehicles: Vehicles
@export var icebergs: IcebergField
@export var sea_caves: SeaCaves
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
	forests.set_collider_view(on)
	structures.set_collider_view(on)
	lighting.set_simple(on)
	for node in decorations:
		node.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
		if node is Node3D:
			(node as Node3D).visible = not on
	editor_stations.set_collider_view(on)
	vehicles.set_collider_view(on)
	player.set_collider_view(on)
	icebergs.set_collider_view(on)
	sea_caves.set_collider_view(on)
