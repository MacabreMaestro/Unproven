class_name ShaderWarmup
extends Node3D
## Draws, once and out of sight behind the loading screen, everything whose shaders the world
## would otherwise only compile when it first shows up: vehicles, icebergs, sea caves, volcano
## smoke and rocks, falling leaves, rain, snow, dust, spray, lightning, and the flat colours of
## the collider view. Compiling a shader takes from a few milliseconds to seconds; done here, it
## happens while the world loads instead of as a pause in the middle of play (the first vehicle
## spawned stopped the world for about 3 s). Godot keeps what it compiled on disk, so the next
## start is quicker still.
##
## Put it in front of the camera; it frees itself after FRAMES frames.

const FRAMES := 6
const MATERIALS: Array[StringName] = [&"vehicle", &"player", &"workbench", &"reef", &"mist", &"rain", &"lightning", &"inland_water_turned"]

var _left := FRAMES


## `particles`: GPUParticles3D of the world to draw a copy of (their process shaders compile too).
static func start(parent: Node, camera: Camera3D, particles: Array[GPUParticles3D]) -> ShaderWarmup:
	var warm := ShaderWarmup.new()
	parent.add_child(warm)
	warm.global_transform = camera.global_transform.translated_local(Vector3(0.0, 0.0, -4.0))
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 0.05
	var shaded: Array[Material] = []
	for material_name in MATERIALS:
		shaded.append(MaterialLibrary.get_material(material_name))
	for path: String in ["res://assets/shaders/iceberg.gdshader", "res://assets/shaders/collider.gdshader", "res://assets/shaders/falling_leaf.gdshader"]:
		var material := ShaderMaterial.new()
		material.shader = load(path)
		shaded.append(material)
	var rock := StandardMaterial3D.new()   # as the volcanoes' boulders
	rock.albedo_color = Color(0.08, 0.075, 0.072)
	shaded.append(rock)
	for k in shaded.size():
		var node := MeshInstance3D.new()
		node.mesh = box
		node.material_override = shaded[k]
		node.position = Vector3((k % 6) * 0.06 - 0.15, (k / 6) * 0.06, 0.0)
		warm.add_child(node)
	for source in particles:
		if source == null:
			continue
		var copy := GPUParticles3D.new()
		copy.amount = 8
		copy.lifetime = source.lifetime
		copy.process_material = source.process_material
		copy.draw_pass_1 = source.draw_pass_1
		copy.local_coords = true
		copy.emitting = true
		copy.visibility_aabb = AABB(Vector3.ONE * -2.0, Vector3.ONE * 4.0)
		warm.add_child(copy)
	var smoke := SmokePlume.new()
	smoke.width = 1.0
	smoke.rise = 3.0
	warm.add_child(smoke)
	return warm


func _process(_delta: float) -> void:
	_left -= 1
	if _left <= 0:
		queue_free()
