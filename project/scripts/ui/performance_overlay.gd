class_name PerformanceOverlay
extends Control
## The performance overlay. F1: a strip of the numbers worth a glance, along the top. F2: a panel
## that comes down from the top left and shows where the time goes: processor, graphics card, what is
## drawn, each part of the game (PerfStats), physics, memory, network.
##
## Nothing is measured unless one of them is open (measuring costs a little itself).

enum Level { OFF, NUMBERS, GRAPHS }

const HISTORY := 240          # frames in the graph
const REFRESH := 0.15         # seconds between redraws: numbers that change faster can't be read
const WIDTH := 540.0
const MARGIN := 16.0
const SLIDE := 0.22           # seconds

# What a frame's time goes into, and its colours: always the same, in this order, told apart by the
# colour-blind too.
const PARTS: Array[StringName] = [&"Game", &"Physics", &"Preparing the picture", &"Waiting"]
const BLUE := Color("338ced")
const ORANGE := Color("e76624")
const AQUA := Color("00a888")
const YELLOW := Color("d28e05")
const MAGENTA := Color("e24d8b")
const IDLE := Color(1, 1, 1, 0.16)
const PART_COLORS: Array[Color] = [BLUE, ORANGE, AQUA, IDLE]
const STAGE_COLORS: Array[Color] = [BLUE, ORANGE, AQUA, YELLOW, MAGENTA]
const SMOOTH := 0.08          # share of the newest frame in what is shown

var level := Level.OFF:
	set = set_level

var _strip: PanelContainer
var _cells: HBoxContainer
var _cell_values := {}        # name -> Label
var _panel: Control
var _marks := GpuMarks.new()
var _font: Font
var _y := 0.0                 # where the panel is drawn next
var _tall := 600.0            # of the panel, as drawn last
var _open := 0.0              # 0..1, how far the panel has come down
var _wait := 0.0
var _measuring := false

var _history: Array[PackedFloat32Array] = []   # for each of PARTS, oldest first
var _part := PackedFloat32Array([0, 0, 0, 0])  # smoothed ms
var _stage := {}                               # smoothed ms
var _systems := {}                             # name -> smoothed ms
var _frame := 16.0
var _gpu := 0.0
var _slowest := 0.0
var _last_usec := 0
# Set by the two nodes that run before and after everything else.
var _game_from := 0
var _game_ms := 0.0
var _physics_from := 0
var _physics_ms := 0.0
var _physics_sum := 0.0


func _ready() -> void:
	name = "PerformanceOverlay"
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_font = get_theme_default_font()
	for part in PARTS:
		var values := PackedFloat32Array()
		values.resize(HISTORY)
		_history.append(values)
	_build_strip()
	_panel = Control.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.draw.connect(_draw_panel)
	add_child(_panel)
	add_child(Edge.new(self, true))
	add_child(Edge.new(self, false))
	set_level(level)


func set_level(value: Level) -> void:
	level = value
	if not is_node_ready():
		return
	PerfStats.enabled = level != Level.OFF
	_strip.visible = level == Level.NUMBERS
	_last_usec = 0
	_wait = 0.0
	if level == Level.OFF:
		_marks.follow(null)
	if _measuring != (level != Level.OFF):
		_measuring = not _measuring
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), _measuring)


func _process(_delta: float) -> void:
	var showing := level == Level.GRAPHS
	var now := Time.get_ticks_usec()
	var real := (now - _last_usec) / 1000.0 if _last_usec > 0 else 0.0
	_last_usec = now
	_open = move_toward(_open, 1.0 if showing else 0.0, minf(real, 50.0) / 1000.0 / SLIDE)
	_panel.visible = _open > 0.0
	_place_panel()
	if level == Level.OFF:
		return
	_marks.follow(get_viewport().get_camera_3d() if showing else null)
	if real > 0.0:
		_measure(real)
	_wait -= real / 1000.0
	if _wait <= 0.0:
		_wait = REFRESH
		if showing:
			_panel.queue_redraw()
		else:
			_fill_strip()


func _measure(real: float) -> void:
	var viewport := get_viewport().get_viewport_rid()
	_gpu = lerpf(_gpu, RenderingServer.viewport_get_measured_render_time_gpu(viewport), SMOOTH)
	var picture := RenderingServer.viewport_get_measured_render_time_cpu(viewport) + RenderingServer.get_frame_setup_time_cpu()
	var parts := [_game_ms, _physics_ms, picture, maxf(0.0, real - _game_ms - _physics_ms - picture)]
	_slowest = 0.0
	for i in PARTS.size():
		_part[i] = lerpf(_part[i], parts[i], SMOOTH)
		var values := _history[i]
		values.remove_at(0)
		values.append(parts[i])
		_history[i] = values
	for k in HISTORY:
		_slowest = maxf(_slowest, _history[0][k] + _history[1][k] + _history[2][k] + _history[3][k])
	_frame = lerpf(_frame, real, SMOOTH)
	if level != Level.GRAPHS:
		return
	var stages := _marks.read(viewport)
	for stage in GpuMarks.STAGES:
		_stage[stage] = lerpf(float(_stage.get(stage, 0.0)), float(stages.get(stage, 0.0)), SMOOTH)
	var sections := PerfStats.last_frame()
	for section: StringName in sections:
		_systems[section] = lerpf(float(_systems.get(section, 0.0)), float(sections[section].get(&"ms", 0.0)), SMOOTH)
	for section: StringName in _systems.keys():
		if not sections.has(section):
			_systems[section] *= 1.0 - SMOOTH
			if _systems[section] < 0.001:
				_systems.erase(section)


# ------------------------------------------------------------------ F1

func _build_strip() -> void:
	_strip = PanelContainer.new()
	_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_strip.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_strip.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_strip.offset_top = 6.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(UI.palette.surface_strong, 0.72)
	style.set_corner_radius_all(6)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 4
	style.content_margin_bottom = 5
	_strip.add_theme_stylebox_override(&"panel", style)
	_cells = HBoxContainer.new()
	_cells.add_theme_constant_override(&"separation", 18)
	_strip.add_child(_cells)
	add_child(_strip)


func _fill_strip() -> void:
	var memory := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var shown := [["FPS", "%d" % roundi(1000.0 / maxf(_frame, 0.1))], ["Frame", "%.1f ms" % _frame], ["Slowest", "%.0f ms" % _slowest],
		["Processor", "%.1f ms" % (_part[0] + _part[1] + _part[2])], ["Graphics", "%.1f ms" % _gpu], ["Physics", "%.1f ms" % _part[1]],
		["Triangles", short(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))],
		["Draws", short(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))], ["Video memory", "%.1f GB" % (memory / 1024.0)]]
	var network: Dictionary = PerfStats.last_frame().get(&"Network", {})
	shown.append(["Ping", "%d ms" % network[&"ping ms"] if network.has(&"ping ms") else ""])
	shown.append(["Version", str(ProjectSettings.get_setting("application/config/version"))])
	var space := size.x - 60.0
	for pair: Array in shown:
		var value: Label = _cell_values.get(pair[0])
		if value == null:
			value = _add_cell(pair[0])
		var cell := value.get_parent() as Control
		value.text = pair[1]
		# In a narrow window the last ones are left out, so it never runs off the screen.
		space -= cell.get_combined_minimum_size().x + 18.0
		cell.visible = space > 0.0 and not value.text.is_empty()
	_strip.reset_size()


func _add_cell(title: String) -> Label:
	var cell := VBoxContainer.new()
	cell.add_theme_constant_override(&"separation", -4)
	var value := Label.new()
	value.add_theme_font_size_override(&"font_size", 17)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var label := Label.new()
	label.text = title
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override(&"font_size", 11)
	label.add_theme_color_override(&"font_color", UI.palette.text_muted)
	cell.add_child(value)
	cell.add_child(label)
	_cells.add_child(cell)
	_cell_values[title] = value
	return value


# ------------------------------------------------------------------ F2

func _place_panel() -> void:
	var fit := minf(1.0, (size.y - 24.0) / _tall)   # on a small screen all of it, smaller
	var ease_out := 1.0 - pow(1.0 - _open, 3.0)
	_panel.scale = Vector2.ONE * fit
	_panel.position = Vector2(12.0, 12.0 - (1.0 - ease_out) * (_tall * fit + 24.0))


func _draw_panel() -> void:
	var p: UiPalette = UI.palette
	var back := StyleBoxFlat.new()
	back.bg_color = Color(p.surface_strong, 0.82)
	back.border_color = Color(p.border, 0.5)
	back.set_border_width_all(1)
	back.set_corner_radius_all(10)
	back.shadow_color = Color(0, 0, 0, 0.35)
	back.shadow_size = 10
	_panel.draw_style_box(back, Rect2(0, 0, WIDTH, _tall))
	_panel.draw_rect(Rect2(0, 14, 3, 44), p.highlight)
	_y = 14.0
	_draw_head(p)
	_draw_history(p)
	_heading("Processor", "%.1f ms of work" % (_part[0] + _part[1] + _part[2]))
	_shares(PARTS, PART_COLORS, _part, "ms")
	_heading("Graphics card", "%.1f ms" % _gpu)
	var stages := PackedFloat32Array()
	for stage in GpuMarks.STAGES:
		stages.append(_stage.get(stage, 0.0))
	_shares(GpuMarks.STAGES, STAGE_COLORS, stages, "ms")
	_draw_triangles()
	_draw_systems(p)
	_draw_facts(p)
	_tall = _y + 12.0


func _text(at: Vector2, text: String, font_size: int, color: Color, right := false) -> void:
	if right:
		at.x -= _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	_panel.draw_string(_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _heading(title: String, value := "") -> void:
	_y += 14.0
	_text(Vector2(MARGIN, _y + 10.0), title, 14, UI.palette.text)
	_text(Vector2(WIDTH - MARGIN, _y + 10.0), value, 13, UI.palette.text_muted, true)
	_y += 18.0


func _draw_head(p: UiPalette) -> void:
	_text(Vector2(MARGIN, _y + 32.0), "%d" % roundi(1000.0 / maxf(_frame, 0.1)), 38, p.text)
	var wide := _font.get_string_size("%d" % roundi(1000.0 / maxf(_frame, 0.1)), HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x
	_text(Vector2(MARGIN + wide + 8.0, _y + 32.0), "fps", 16, p.text_muted)
	_text(Vector2(WIDTH - MARGIN, _y + 14.0), "%.1f ms a frame, slowest %.0f ms" % [_frame, _slowest], 14, p.text, true)
	_text(Vector2(WIDTH - MARGIN, _y + 33.0), _verdict(), 13, p.highlight, true)
	_y += 46.0


## What a faster frame would have to come from.
func _verdict() -> String:
	var work := _part[0] + _part[1] + _part[2]
	if _gpu > _frame * 0.72:
		var most := 0
		for i in GpuMarks.STAGES.size():
			if float(_stage.get(GpuMarks.STAGES[i], 0.0)) > float(_stage.get(GpuMarks.STAGES[most], 0.0)):
				most = i
		return "Held up by the graphics card: %s" % String(GpuMarks.STAGES[most]).to_lower()
	if work > _frame * 0.72:
		var most := 0
		for i in 3:
			most = i if _part[i] > _part[most] else most
		return "Held up by the processor: %s" % String(PARTS[most]).to_lower()
	return "Nothing held up: the frame limit sets the pace"


## The last frames, one thin column each, split up like the bar below it.
func _draw_history(p: UiPalette) -> void:
	const TALL := 84.0
	var wide := WIDTH - 2.0 * MARGIN - 34.0
	var top := clampf(_slowest * 1.1, 20.0, 100.0)
	var area := Rect2(MARGIN, _y, wide, TALL)
	_panel.draw_rect(area, Color(1, 1, 1, 0.04))
	var step := wide / HISTORY
	var low := PackedFloat32Array()
	low.resize(HISTORY)
	for i in PARTS.size():
		var lines := PackedVector2Array()
		lines.resize(HISTORY * 2)
		for k in HISTORY:
			var x := area.position.x + (k + 0.5) * step
			var high := minf(low[k] + _history[i][k], top)
			lines[k * 2] = Vector2(x, area.end.y - low[k] / top * TALL)
			lines[k * 2 + 1] = Vector2(x, area.end.y - high / top * TALL)
			low[k] = high
		_panel.draw_multiline(lines, PART_COLORS[i], step)
	for mark: float in [1000.0 / 60.0, 1000.0 / 30.0]:
		if mark < top:
			var y := area.end.y - mark / top * TALL
			_panel.draw_line(Vector2(area.position.x, y), Vector2(area.end.x, y), Color(p.text, 0.35), 1.0)
			_text(Vector2(area.end.x + 4.0, y + 4.0), "%d fps" % roundi(1000.0 / mark), 10, p.text_muted)
	_y += TALL


## One bar cut into shares, and under it what each is, in two columns.
func _shares(names: Array[StringName], colors: Array[Color], values: PackedFloat32Array, unit: String) -> void:
	const TALL := 14.0
	var p: UiPalette = UI.palette
	var all := 0.0
	for v in values:
		all += v
	var wide := WIDTH - 2.0 * MARGIN
	var x := MARGIN
	for i in values.size():
		var w := wide * values[i] / maxf(all, 0.0001)
		if w > 2.5:
			_panel.draw_rect(Rect2(x, _y, w - 2.0, TALL), colors[i])
		x += w
	_y += TALL + 5.0
	for i in values.size():
		var left := MARGIN + (wide * 0.5 + 8.0) * (i % 2)
		var y := _y + int(i / 2) * 17.0
		_panel.draw_rect(Rect2(left, y + 3.0, 9, 9), colors[i])
		_text(Vector2(left + 15.0, y + 12.0), names[i], 12, p.text_muted)
		var amount := "%.1f ms" % values[i] if unit == "ms" else short(values[i])
		var right := left + wide * 0.5 - 8.0
		_text(Vector2(right - 38.0, y + 12.0), amount, 12, p.text, true)
		_text(Vector2(right, y + 12.0), "%d %%" % roundi(100.0 * values[i] / maxf(all, 0.0001)), 12, p.text_muted, true)
	_y += ceili(values.size() / 2.0) * 17.0


func _draw_triangles() -> void:
	var viewport := get_viewport().get_viewport_rid()
	var values := PackedFloat32Array()
	var draws := 0
	for kind: int in [RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS]:
		values.append(RenderingServer.viewport_get_render_info(viewport, kind, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME))
		draws += RenderingServer.viewport_get_render_info(viewport, kind, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
	_heading("Triangles", "%s in %s draws" % [short(values[0] + values[1] + values[2]), short(draws)])
	_shares([&"The world", &"Shadows", &"Interface"], [BLUE, ORANGE, AQUA], values, "")


## Every part of the game that reports to PerfStats, the costliest first.
func _draw_systems(p: UiPalette) -> void:
	_heading("Parts of the game", "processor time, and what they handle")
	var sections := PerfStats.last_frame()
	var names := _systems.keys()
	names.sort_custom(func(a: StringName, b: StringName) -> bool: return _systems[a] > _systems[b])
	var most := maxf(1.0, _systems[names[0]] if names else 0.0)
	for section: StringName in names.slice(0, 10):
		if section in [&"Physics", &"Network"]:
			continue
		_text(Vector2(MARGIN, _y + 12.0), section, 12, p.text_muted)
		var wide: float = 84.0 * _systems[section] / most
		_panel.draw_rect(Rect2(MARGIN + 178.0, _y + 4.0, 84.0, 8.0), Color(1, 1, 1, 0.05))
		_panel.draw_rect(Rect2(MARGIN + 178.0, _y + 4.0, maxf(wide, 1.0), 8.0), BLUE)
		_text(Vector2(MARGIN + 316.0, _y + 12.0), "%.2f ms" % _systems[section], 12, p.text, true)
		var extra := PackedStringArray()
		var values: Dictionary = sections.get(section, {})
		for what: StringName in values:
			if what != &"ms":
				extra.append("%s %s" % [short(float(values[what])), what])
		_panel.draw_string(_font, Vector2(MARGIN + 326.0, _y + 12.0), ", ".join(extra), HORIZONTAL_ALIGNMENT_LEFT, WIDTH - MARGIN * 2.0 - 326.0, 11, p.text_muted)
		_y += 17.0


## Small tiles of plain numbers: physics, memory, network.
func _draw_facts(p: UiPalette) -> void:
	var sections := PerfStats.last_frame()
	var mega := 1.0 / 1048576.0
	var rows := [["Physics", sections.get(&"Physics", {})],
		["Memory, MB", {&"textures": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) * mega, &"meshes": Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) * mega,
			&"video in all": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) * mega, &"main": Performance.get_monitor(Performance.MEMORY_STATIC) * mega}],
		["Network", sections.get(&"Network", {})]]
	for row: Array in rows:
		var values: Dictionary = row[1]
		if values.is_empty():
			continue
		_heading(row[0])
		var count := values.size()
		var wide := (WIDTH - 2.0 * MARGIN + 6.0) / count
		var x := MARGIN
		for what: StringName in values:
			_panel.draw_rect(Rect2(x, _y, wide - 6.0, 34.0), Color(1, 1, 1, 0.05))
			var value: float = values[what]
			_text(Vector2(x + 8.0, _y + 16.0), "%.2f" % value if what == &"step ms" else short(value), 14, p.text)
			_text(Vector2(x + 8.0, _y + 29.0), what, 10, p.text_muted)
			x += wide
		_y += 34.0


static func short(value: float) -> String:
	if value >= 1e6:
		return "%.1fM" % (value / 1e6)
	if value >= 1e4:
		return "%.0fk" % (value / 1e3)
	return "%d" % value


## Runs before or after every other node, to time the game's own code.
class Edge extends Node:
	var _owner: PerformanceOverlay
	var _first: bool

	func _init(overlay: PerformanceOverlay, first: bool) -> void:
		_owner = overlay
		_first = first
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = -100000 if first else 100000
		process_physics_priority = process_priority

	func _process(_delta: float) -> void:
		if _first:
			_owner._game_from = Time.get_ticks_usec()
			_owner._physics_ms = _owner._physics_sum   # its ticks of this frame came before
			_owner._physics_sum = 0.0
		else:
			_owner._game_ms = (Time.get_ticks_usec() - _owner._game_from) / 1000.0

	func _physics_process(_delta: float) -> void:
		if _first:
			_owner._physics_from = Time.get_ticks_usec()
		else:
			_owner._physics_sum += (Time.get_ticks_usec() - _owner._physics_from) / 1000.0
