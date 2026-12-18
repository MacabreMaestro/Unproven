class_name PerformanceOverlay
extends Control
## The performance overlay. F1: a line of numbers at the top of the screen. F2: the same plus
## graphs of the last few seconds and a breakdown by system (PerfStats).
##
## GPU time is measured only while the overlay is open (it costs a little itself).

enum Level { OFF, NUMBERS, GRAPHS }

const HISTORY := 240                 # samples kept for the graphs (about 4 s at 60 fps)
const GRAPH_SIZE := Vector2(300, 54)
const PANEL_WIDTH := 640.0

var level := Level.OFF:
	set = set_level

var _numbers: Label
var _panel: PanelContainer
var _graphs: Control
var _breakdown: Label
var _series := {}                    # name -> PackedFloat32Array
var _measuring := false
var _font_size := 13


func _ready() -> void:
	name = "PerformanceOverlay"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	# The numbers along the top in the middle, the panel on the right: the controls hint is on the
	# left, the hotbar at the bottom.
	_numbers = Label.new()
	_numbers.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 6)
	_numbers.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_numbers.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_numbers.add_theme_font_size_override(&"font_size", 14)
	_numbers.add_theme_color_override(&"font_outline_color", Color.BLACK)
	_numbers.add_theme_constant_override(&"outline_size", 4)
	add_child(_numbers)

	_panel = PanelContainer.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	_panel.offset_top = 32
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_panel.custom_minimum_size.x = PANEL_WIDTH
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, 0.82)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	_panel.add_theme_stylebox_override(&"panel", style)
	add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 8)
	_panel.add_child(column)
	_graphs = Control.new()
	_graphs.custom_minimum_size = Vector2(PANEL_WIDTH - 20, (GRAPH_SIZE.y + 22) * 2)
	_graphs.draw.connect(_draw_graphs)
	column.add_child(_graphs)
	_breakdown = Label.new()
	_breakdown.add_theme_font_size_override(&"font_size", _font_size)
	column.add_child(_breakdown)
	for key in ["fps", "frame", "gpu", "memory"]:
		var values := PackedFloat32Array()
		values.resize(HISTORY)
		_series[key] = values
	set_level(level)


func set_level(value: Level) -> void:
	level = value
	if not is_node_ready():
		return
	visible = level != Level.OFF
	_panel.visible = level == Level.GRAPHS
	PerfStats.enabled = level != Level.OFF
	_measure(level != Level.OFF)


func _measure(on: bool) -> void:
	if on == _measuring:
		return
	_measuring = on
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), on)


func _process(delta: float) -> void:
	if level == Level.OFF:
		return
	var fps := Engine.get_frames_per_second()
	var frame_ms := delta * 1000.0
	var viewport := get_viewport().get_viewport_rid()
	var gpu_ms := RenderingServer.viewport_get_measured_render_time_gpu(viewport)
	var cpu_ms := RenderingServer.viewport_get_measured_render_time_cpu(viewport) + RenderingServer.get_frame_setup_time_cpu()
	var memory := (Performance.get_monitor(Performance.MEMORY_STATIC) + Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0
	var draws := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var triangles := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	_numbers.text = "FPS %d   %.1f ms   GPU %.1f ms   %s draws   %s triangles   %.0f MB   %s" % [
		fps, frame_ms, gpu_ms, _short(draws), _short(triangles), memory, GameInfo.version_string()]
	if level != Level.GRAPHS:
		return
	_push("fps", fps)
	_push("frame", frame_ms)
	_push("gpu", gpu_ms)
	_push("memory", memory)
	_graphs.queue_redraw()
	_breakdown.text = _breakdown_text(frame_ms, gpu_ms, cpu_ms)


func _push(key: String, value: float) -> void:
	var values: PackedFloat32Array = _series[key]
	values.remove_at(0)
	values.append(value)
	_series[key] = values


## Text bars: CPU time per system, then what each draws.
func _breakdown_text(frame_ms: float, gpu_ms: float, cpu_ms: float) -> String:
	var lines := PackedStringArray()
	var physics := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var process := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	lines.append("Frame %.1f ms   game code %.1f ms   physics %.1f ms   render CPU %.1f ms   GPU %.1f ms" % [frame_ms, process, physics, cpu_ms, gpu_ms])
	lines.append("Video memory %.0f MB (textures %.0f, buffers %.0f)   objects %d   nodes %d" % [
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_NODE_COUNT)])
	lines.append("")
	var sections := PerfStats.last_frame()
	var names := sections.keys()
	names.sort_custom(func(a: StringName, b: StringName) -> bool:
		return float(sections[a].get(&"ms", 0.0)) > float(sections[b].get(&"ms", 0.0)))
	var widest := maxf(1.0, process + physics)
	for section: StringName in names:
		var values: Dictionary = sections[section]
		var ms := float(values.get(&"ms", 0.0))
		var bar := "█".repeat(int(round(clampf(ms / widest, 0.0, 1.0) * 24.0)))
		var extra := PackedStringArray()
		for what: StringName in values:
			if what != &"ms":
				extra.append("%s %s" % [_short(float(values[what])), what])
		lines.append("%-22s %5.2f ms %-24s %s" % [section, ms, bar, ", ".join(extra)])
	return "\n".join(lines)


func _draw_graphs() -> void:
	var font := get_theme_default_font()
	var specs := [["fps", "FPS", Color(0.55, 0.9, 0.55)], ["frame", "Frame ms", Color(0.95, 0.8, 0.4)],
		["gpu", "GPU ms", Color(0.5, 0.75, 1.0)], ["memory", "Memory MB", Color(0.85, 0.6, 0.95)]]
	for i in specs.size():
		var spec: Array = specs[i]
		var values: PackedFloat32Array = _series[spec[0]]
		var origin := Vector2((i % 2) * (GRAPH_SIZE.x + 16), int(i / 2) * (GRAPH_SIZE.y + 22) + 16)
		var top := 1.0
		for v in values:
			top = maxf(top, v)
		top *= 1.15
		_graphs.draw_rect(Rect2(origin, GRAPH_SIZE), Color(1, 1, 1, 0.06))
		var points := PackedVector2Array()
		for k in values.size():
			points.append(origin + Vector2(GRAPH_SIZE.x * k / float(HISTORY - 1), GRAPH_SIZE.y * (1.0 - values[k] / top)))
		_graphs.draw_polyline(points, spec[2], 1.5)
		_graphs.draw_string(font, origin + Vector2(0, -4), "%s  %.1f  (top %.0f)" % [spec[1], values[HISTORY - 1], top / 1.15],
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12, spec[2])


static func _short(value: float) -> String:
	if value >= 1e6:
		return "%.1fM" % (value / 1e6)
	if value >= 1e4:
		return "%.0fk" % (value / 1e3)
	return "%d" % value
