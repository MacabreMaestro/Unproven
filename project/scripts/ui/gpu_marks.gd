class_name GpuMarks
extends RefCounted
## How long the graphics card takes for each stage of a picture. Marks in time are set between the
## stages of the camera in use (Godot itself tells only the whole). Only while the F2 panel is open.

const SHADOWS := &"Shadows and depth"
const SOLID := &"Ground, trees, shading"
const SKY := &"Sky"
const THROUGH := &"Water, clouds, fog, rain"
const FINISH := &"Finish and interface"
const STAGES: Array[StringName] = [SHADOWS, SOLID, SKY, THROUGH, FINISH]

var _compositor: Compositor
var _camera: Camera3D


## Call every frame with the camera in use; null takes the marks away.
func follow(camera: Camera3D) -> void:
	if camera == _camera and is_instance_valid(camera):
		return
	if is_instance_valid(_camera) and _camera.compositor == _compositor:
		_camera.compositor = null
	_camera = camera
	if camera == null or camera.compositor != null or RenderingServer.get_rendering_device() == null:
		return
	if _compositor == null:
		_compositor = Compositor.new()
		var effects: Array[CompositorEffect] = []
		for stage: Array in [[CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, SHADOWS], [CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, SOLID],
				[CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, SKY], [CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, THROUGH]]:
			effects.append(Mark.new(stage[0], stage[1]))
		_compositor.compositor_effects = effects
	camera.compositor = _compositor


## Stage -> milliseconds, of the last picture that is finished. Empty if nothing is known.
func read(viewport: RID) -> Dictionary:
	var out := {}
	var device := RenderingServer.get_rendering_device()
	if device == null:
		return out
	var from := "vp_begin_%d" % viewport.get_id()
	var to := "vp_end_%d" % viewport.get_id()
	var last := -1
	for i in device.get_captured_timestamps_count():
		var mark := device.get_captured_timestamp_name(i)
		var at := device.get_captured_timestamp_gpu_time(i)
		if mark == from:
			last = at
		elif last < 0:
			continue
		elif mark == to:
			out[FINISH] = maxf(0.0, (at - last) / 1e6)
			return out
		elif mark.begins_with("unp_"):
			var stage := StringName(mark.trim_prefix("unp_"))
			out[stage] = float(out.get(stage, 0.0)) + maxf(0.0, (at - last) / 1e6)
			last = at
	return {}


class Mark extends CompositorEffect:
	var _name: String

	func _init(when: CompositorEffect.EffectCallbackType, stage: StringName) -> void:
		effect_callback_type = when
		_name = "unp_" + stage

	func _render_callback(_type: int, _data: RenderData) -> void:   # on the render thread
		RenderingServer.get_rendering_device().capture_timestamp(_name)
