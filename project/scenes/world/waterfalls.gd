class_name Waterfalls
extends Node3D
## Spray and mist at the waterfalls near the camera (src/core/worldgen/waters.h: Course::Fall).
## Drops are thrown off all the way down, thick spray bursts up where the water lands, and fine
## mist drifts away with the wind. The falling water itself is part of the river's mesh.
##
## Multiplayer: follows from the map and the seed; nothing is sent.

const REACH := 1400.0          # metres
const MOST := 5                # falls with spray at once, the nearest ones
const CHECK_EVERY := 1.0       # seconds

@export var physics_world: UnpPhysicsWorld
@export var weather: Weather
@export var lighting: LightingRig

var _surface: UnpWorldSurface
var _shown := {}               # Vector2i -> {root, drops, burst, mist, fall}
var _check := 0.0


func setup(surface: UnpWorldSurface) -> void:
	_surface = surface


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if _surface == null or camera == null or DisplayServer.get_name() == "headless":
		return
	_check -= delta
	if _check <= 0.0:
		_check = CHECK_EVERY
		_look_around(physics_world.to_world(camera.global_position))
	if _shown.is_empty():
		return
	var light := lighting.cloud_color / 0.62 if lighting else Vector3.ONE
	for key: Vector2i in _shown:
		var parts: Dictionary = _shown[key]
		var fall: PackedFloat64Array = parts.fall
		var at := physics_world.from_world(fall[0], fall[3], fall[1])
		var upright := physics_world.get_upright(at)
		(parts.root as Node3D).global_transform = Transform3D(upright, at)
		var wind := upright.inverse() * weather.wind_at(at)
		var mist := (parts.mist as GPUParticles3D).process_material as ParticleProcessMaterial
		mist.gravity = Vector3(wind.x * 0.25, 0.12, wind.z * 0.25)
		for one: GPUParticles3D in [parts.drops, parts.burst, parts.mist]:
			var material := (one.draw_pass_1 as QuadMesh).material as StandardMaterial3D
			var base: Color = one.get_meta(&"color")
			material.albedo_color = Color(base.r * light.x, base.g * light.y, base.b * light.z, base.a)


func _look_around(place: PackedFloat64Array) -> void:
	var found := _surface.get_falls(place[0], place[2], REACH)
	var falls: Array = []
	for i in range(0, found.size(), 7):
		falls.append([Vector2(found[i] - place[0], found[i + 1] - place[2]).length(), found.slice(i, i + 7)])
	falls.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var wanted := {}
	for entry: Array in falls.slice(0, MOST):
		var fall: PackedFloat64Array = entry[1]
		var key := Vector2i(roundi(fall[0]), roundi(fall[1]))
		wanted[key] = true
		if not _shown.has(key):
			_shown[key] = _build(fall)
	for key: Vector2i in _shown.keys():
		if not wanted.has(key):
			(_shown[key].root as Node).queue_free()
			_shown.erase(key)


## In the fall's own frame: its foot at the origin, map directions, +y up.
func _build(fall: PackedFloat64Array) -> Dictionary:
	var tall := fall[2] - fall[3]
	var half := fall[4]
	var way := Vector3(fall[5], 0.0, fall[6])
	var across := Vector3(-way.z, 0.0, way.x)
	var turned := Basis(across, Vector3.UP, across.cross(Vector3.UP))
	var root := Node3D.new()
	add_child(root)
	var size := clampf(sqrt(tall * half), 2.0, 30.0)
	# How long the water takes to come down.
	var seconds := sqrt(2.0 * tall / 9.8)

	var drops := _emitter(int(clampf(60.0 * half * seconds, 80.0, 700.0)), seconds * 0.9, Color(0.93, 0.97, 1.0, 0.5), 0.09 + 0.004 * tall)
	var p := drops.process_material as ParticleProcessMaterial
	p.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	var flung := 1.0 + 0.14 * tall   # how far the water lands from the face (waters.cpp)
	p.emission_box_extents = Vector3(half, tall * 0.5, flung * 0.3)
	p.direction = Vector3(0.0, 0.0, 1.0) if turned.z.dot(way) > 0.0 else Vector3(0.0, 0.0, -1.0)
	p.spread = 35.0
	p.initial_velocity_min = 0.5
	p.initial_velocity_max = 2.5
	p.gravity = Vector3(0.0, -7.0, 0.0)
	drops.transform = Transform3D(turned, Vector3.UP * tall * 0.5 - way * flung * 0.35)
	root.add_child(drops)

	var burst := _emitter(int(clampf(90.0 * half, 100.0, 700.0)), 1.1, Color(0.95, 0.98, 1.0, 0.45), 0.16 + 0.02 * size)
	p = burst.process_material as ParticleProcessMaterial
	p.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(half, 0.1, 0.8)
	p.direction = Vector3.UP
	p.spread = 55.0
	p.initial_velocity_min = 0.8
	p.initial_velocity_max = 1.6 + 1.1 * sqrt(tall)
	p.gravity = Vector3(0.0, -6.0, 0.0)
	burst.transform = Transform3D(turned, Vector3.ZERO)
	root.add_child(burst)

	var mist := _emitter(90, 7.0, Color(0.86, 0.91, 0.95, 0.1), size * 0.9)
	p = mist.process_material as ParticleProcessMaterial
	p.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(half, tall * 0.2, 1.0)
	p.direction = (turned.inverse() * (way + Vector3.UP * 1.2)).normalized()
	p.spread = 40.0
	p.initial_velocity_min = 0.2
	p.initial_velocity_max = 0.5 + 0.06 * size
	p.damping_min = 0.05
	p.damping_max = 0.15
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.35))
	grow.add_point(Vector2(1.0, 1.0))
	var growing := CurveTexture.new()
	growing.curve = grow
	p.scale_curve = growing
	mist.transform = Transform3D(turned, Vector3.UP * tall * 0.15)
	root.add_child(mist)
	return {root = root, drops = drops, burst = burst, mist = mist, fall = fall}


func _emitter(amount: int, lifetime: float, color: Color, width: float) -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.scale_min = 0.5
	process.scale_max = 1.2
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.15, 0.6, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0), Color.WHITE, Color(1, 1, 1, 0.7), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	process.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * width
	var material := (MaterialLibrary.get_material(&"mist") as StandardMaterial3D).duplicate() as StandardMaterial3D
	material.albedo_color = color
	quad.material = material
	var out := GPUParticles3D.new()
	out.amount = amount
	out.lifetime = lifetime
	out.preprocess = lifetime
	out.randomness = 1.0
	out.process_material = process
	out.draw_pass_1 = quad
	out.local_coords = true
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	out.visibility_aabb = AABB(Vector3.ONE * -120.0, Vector3.ONE * 240.0)
	out.set_meta(&"color", color)
	return out


## For the performance overlay and tests.
func shown_count() -> int:
	return _shown.size()
