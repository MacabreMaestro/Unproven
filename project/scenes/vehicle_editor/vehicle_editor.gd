class_name VehicleEditor
extends CanvasLayer
## Where vehicles are built, opened at a vehicle editor (World). It covers the world, which isn't
## drawn meanwhile apart from the editor's own picture of it; the character stands still and the
## physics goes on. Everything here happens only on this computer, so it costs a shared world
## nothing, and what is in the editor is the same in every world and on every server
## (VehicleLibrary.current()). Players who build together (SharedBuild) tell only one another; at
## somebody else's vehicle `design` is a copy of theirs.
##
## Nothing is saved to a vehicle's file unless the player saves it: what is in the editor is kept
## apart (VehicleLibrary.keep_current()), and leaving or starting another one asks first.
##
## This is the tools and the files. The parts are in UnpBuild (C++, VehicleDesign.build), what is
## drawn in EditorStage, the camera in EditorCamera, buttons and panels in VehicleEditorUi, drags
## in EditorDrag, the select tool's box and clipboard in BuildSelection.

signal closed
signal area_wanted(cells: Vector3i)   # another size of the building area was chosen (the world decides)

const TOO_LARGE := "This vehicle is larger than the building area of this workbench. Editor Settings, Building Area makes it larger."
const NO_AREA := "The vehicle would be larger than the building area of this workbench. Editor Settings sets its size."

## What a click does. Placing is what happens when no other tool is chosen; the mirror is only a
## menu (EditorToolPanel.MIRROR) and leaves the tool as it is. The colors stay open while parts are placed.
enum Tool {PLACE, DELETE, PAINT, LOGIC, TUNE, BODIES, SELECT, MOVE, STRETCH, VOLUMES, MATERIAL}

const SLOTS := 10
const CLASH_EVERY := 1.0           # seconds between looks for parts in the ground (with the world behind)
const CLASH_MOST := 6000           # parts: more, and they aren't looked for
## Parts first placed upside down (turned half round z), as their pictures show them: heavy duty
## hinges, whose pistons are under them as built and would otherwise not be seen.
const PLACED_FLIPPED: Array[StringName] = [&"hinge_heavy", &"hinge_heavy_large"]
## Which way these parts point: they turn to stand on what they are put on.
const POINTING := {&"servo": Vector3i.UP, &"servo_3x3": Vector3i.UP, &"servo_heavy": Vector3i.UP, &"servo_heavy_turned": Vector3i.UP, &"servo_heavy_large": Vector3i.UP, &"servo_heavy_large_turned": Vector3i.UP, &"carriage": Vector3i.UP, &"carriage_heavy": Vector3i.UP, &"hinge": Vector3i.UP, &"hinge_bent": Vector3i.UP,
	&"hinge_3x3": Vector3i.UP, &"hinge_half": Vector3i.UP, &"hinge_bent_half": Vector3i.UP, &"dial": Vector3i.UP, &"processor": Vector3i.UP, &"processor_1x2": Vector3i.UP,
	&"processor_2x2": Vector3i.UP, &"knob": Vector3i.UP, &"switch": Vector3i.UP, &"button": Vector3i.UP, &"slider": Vector3i.UP, &"light": Vector3i.UP, &"indicator": Vector3i.UP, &"bulb": Vector3i.UP, &"pipe_small": Vector3i.BACK,
	&"pipe_small_bend": Vector3i.BACK, &"pipe_large": Vector3i.BACK, &"pipe_large_bend": Vector3i.BACK,
	&"panel": Vector3i.BACK, &"panel_triangle": Vector3i.BACK, &"panel_mitre": Vector3i.BACK, &"glass": Vector3i.BACK,
	&"panel_thin": Vector3i.BACK, &"panel_thin_triangle": Vector3i.BACK, &"panel_thin_mitre": Vector3i.BACK,
	&"glass_triangle": Vector3i.BACK, &"shaft": Vector3i.BACK, &"shaft_corner": Vector3i.BACK, &"shaft_tee": Vector3i.BACK, &"hub": Vector3i.RIGHT, &"wishbone": Vector3i.RIGHT, &"wheel": Vector3i.RIGHT, &"handle": Vector3i.BACK, &"handle_wide": Vector3i.BACK, &"ladder": Vector3i.BACK}
## The key of each tool (and of the mirror's menu).
const KEYS := {Tool.DELETE: &"editor_delete", Tool.PAINT: &"editor_paint", Tool.LOGIC: &"editor_logic", Tool.TUNE: &"editor_tune",
	Tool.BODIES: &"editor_bodies", Tool.SELECT: &"editor_select", Tool.MOVE: &"editor_move_tool", Tool.STRETCH: &"editor_stretch",
	Tool.VOLUMES: &"editor_volumes", Tool.MATERIAL: &"editor_material", EditorToolPanel.MIRROR: &"editor_mirror"}
const MOST_COUPLINGS := 200        # ends of engines marked at most
const MOST_VOLUMES := 400          # closed spaces the volume tool shows at most
## How strongly the volume tool shows a space of each kind (VehicleDesign.VOLUME_KINDS).
const VOLUME_ALPHA: Array[float] = [0.3, 0.55, 0.78]
const GHOST_FILL := 0.4
const PRIMARY := 1                 # Part::kPrimary (C++): the body on this servo or hinge collides with everything
const MAIN_BODY := Color(0.78, 0.8, 0.84)

var design: VehicleDesign
var stage: EditorStage
var view := EditorCamera.new()
var ui: VehicleEditorUi
var tool := Tool.PLACE
var mirror_menu := false           # the mirror's menu is open (whatever tool is used)
var paint_menu := false            # the colors are open: with the paint tool, and then until they are closed
var area_cells := Vector3i.ONE * VehicleDesign.AREA   # how large the building area here is (EditorStations.size_of())
var part := &"block"
var _program := {}                   # a preset or saved processor chosen from the parts (choose_program())
var sharing: SharedBuild           # building together, or null
var selection := BuildSelection.new()
const MATERIAL_TWICE_MS := 450      # Set Material pressed again within this: every part, not only light alloy
var _material_pressed := -MATERIAL_TWICE_MS   # when it was last pressed (ms)

var _player: Player
var _hud: Control
var _area_frame: Callable          # () -> Transform3D: the area of this vehicle editor in the scene
var station := -1                  # which vehicle editor of the world this is (EditorStations), -1: none
var _vehicles: Vehicles            # of the world around the vehicle editor, or null
var _spawning := false
var _dialog: Control               # a question or the list of vehicles over the editor

var _turn := 0                     # how the part is turned (0..23)
var _turned_by_hand := false       # else POINTING parts turn by themselves
var _setup := 0                    # the cylinders a crankshaft is placed with (Ctrl + click on one that has some)
var _stretch := Vector3i.ZERO      # the part is placed stretched to this box before it is turned (Ctrl + click on a stretched one), or as it is
var _aim := {}                     # UnpBuild.cast() under the mouse (or the floor of an empty editor)
var _press := {}                   # what the mouse went down on, while it is held; see _press_*()
var _held_mouse := Vector2(-1, -1)  # where the mouse was when the view began to turn during a drag
var _paint_key := ""                # what _paint_lines were worked out for
var _paint_lines := PackedVector3Array()
const MOST_OUTLINED := 6000         # faces the paint tool outlines at most (a whole large vehicle)
var _pasting := false              # the clipboard is shown in the selection box, to be moved, turned and placed
var _paste_low := Vector3i.ZERO    # ... with its low corner here
var _paste_was := [Vector3i.ZERO, Vector3i.ZERO]   # the selection before pasting began (back on Esc)
var _merging := {}                 # the body chosen with the bodies tool: a click on another merges the two
var _body_parts := {}              # body id -> its parts ({at, shape, turn}), found when first wanted
static var _tunable := PackedInt32Array()   # _tunable_shapes()
var _tuned: Variant = null         # the cell of the part whose options are shown
var _stretching := {}              # the part the stretch tool works on (UnpBuild.get_part()), or {}
var _stretch_alone := UnpBuild.new()   # that part alone: the mouse finds its sides through the rest
var _place := Vector3.ZERO         # cell 0 in the area as shown, metres
var _to_draw := {}                 # chunks that have changed since the last frame
var _bodies: Array = []            # UnpBuild.get_bodies(), [] when it has to be found again
var _backed_up := -INF             # when (seconds)
var _parts_changed := false        # what goes by all parts is found again in the next frame
var _clash_wait := 0.0             # seconds until the parts in the ground or in the way are found again
var _volumes_key := ""             # what the spaces the volume tool shows are of ("": none shown)
var _volume_under := -1            # the space under the mouse (the volume tool)
var _materials_key := ""           # what the material tool shows is of ("": nothing shown)
var _volume_chosen: Variant = null # the first cell of the space clicked with it, shown on the left


func _ready() -> void:
	layer = 30
	visible = false
	set_process(false)
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_mouse())
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if visible and section in ["interface", "controls", "editor"]:
			_show_settings())


func _exit_tree() -> void:
	if visible:
		VehicleLibrary.keep_current()
		get_tree().root.disable_3d = false


func is_open() -> bool:
	return visible


func open(player: Player, hud: Control, area_frame := Callable(), vehicles: Vehicles = null, shared_build: SharedBuild = null) -> void:
	if visible:
		return
	if ui == null:
		ui = VehicleEditorUi.new(self)
		add_child(ui)
		stage = ui.stage
		ui.logic_view.to_screen = _seen_at
	sharing = shared_build
	if sharing:
		sharing.set_editing(true)
		sharing.changed.connect(_on_sharing_changed)
		sharing.notice.connect(ui.say)
		sharing.visit_began.connect(_begin_visit)
		sharing.visit_ended.connect(_end_visit)
	_player = player
	_hud = hud
	_area_frame = area_frame
	_vehicles = vehicles
	_player.active = false
	_hud.visible = false
	visible = true
	set_process(true)
	_use(VehicleLibrary.current())
	get_tree().root.disable_3d = true   # the world is drawn only in the editor's own picture
	mirror_menu = false
	paint_menu = false
	set_tool(Tool.PLACE)
	_show_settings()
	ui.show_sharing()
	UI.push_focus_scope(ui)
	_update_mouse()


func close() -> void:
	if not visible:
		return
	if is_instance_valid(_dialog):
		_dialog.queue_free()
	_take_thumbnail()
	VehicleLibrary.keep_current()
	if sharing:
		sharing.changed.disconnect(_on_sharing_changed)
		sharing.notice.disconnect(ui.say)
		sharing.visit_began.disconnect(_begin_visit)
		sharing.visit_ended.disconnect(_end_visit)
		sharing.set_editing(false)
	ui.chat.set_sharing(null)
	_stop_moving()
	_use(null)
	ui.clear()
	stage.set_background("light", null)   # lets go of the world
	visible = false
	set_process(false)
	get_tree().root.disable_3d = false
	UI.pop_focus_scope(ui)
	UI.clear_focus()
	_hud.visible = true
	_player.active = true
	_player.update_mouse_mode()
	closed.emit()


## Leaves, asking first what to do with changes that aren't saved. Not saving keeps them in the
## editor all the same.
func ask_close() -> void:
	if _is_busy():
		return
	if is_visiting() or not design.unsaved:
		close()
		return
	_dialog = UiDialog.ask(ui, "Save before leaving?", "%s has changes that aren't saved. They stay in the editor either way." % _called(),
		{"Save": func() -> void: save(close), "Don't Save": close})


func _called() -> String:
	return "This vehicle" if design.name.is_empty() else design.name


func _update_mouse() -> void:
	if not visible:
		return
	if Game.state != Game.State.IN_GAME:
		_stop_moving()
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _is_busy() -> bool:
	return _spawning or is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion()


func is_centred() -> bool:
	return bool(Settings.get_value("editor", "auto_centre"))


# ------------------------------------------------------------------ building together

func is_visiting() -> bool:
	return design != null and design != VehicleLibrary.current()


func _begin_visit() -> void:
	_take_thumbnail()
	VehicleLibrary.keep_current()
	ui.close_panels()
	_use(sharing.visit.design)


func _end_visit(reason: String) -> void:
	if is_visiting():
		_use(VehicleLibrary.current())
		ui.say((reason + ". " if not reason.is_empty() else "") + "This is your own vehicle again.")


func _on_sharing_changed() -> void:
	ui.show_sharing()
	_refresh()


## False, and says so, at a vehicle that may only be looked at.
func _may_change() -> bool:
	if design.locked:
		ui.say("You can only watch. %s hasn't unlocked this vehicle for building." % Net.member_name(sharing.visit.host))
	return not design.locked


func _may_change_extras() -> bool:
	return _may_change()


# ------------------------------------------------------------------ the vehicle

## Shows this one from now on. Null: none, the editor closes.
func _use(which: VehicleDesign) -> void:
	if design:
		design.changed.disconnect(_on_changed)
		design.replaced.disconnect(_on_replaced)
		design.extras_changed.disconnect(_on_extras_changed)
	design = which
	if design:
		design.area = area_cells
		view.design = design
		ui.logic_view.design = design
		design.changed.connect(_on_changed)
		design.replaced.connect(_on_replaced)
		design.extras_changed.connect(_on_extras_changed)
		_on_replaced()


## The building area is this large (cells) from now on.
func set_area(cells: Vector3i) -> void:
	area_cells = cells
	if design == null or design.area == cells:
		return
	design.area = cells
	design.settle(is_centred())
	stage.set_area(cells)
	ui.tools.say_where(design.shift)
	ui.show_settings()
	if not design.is_in_area():
		ui.say(TOO_LARGE)


func _on_changed(chunks: Array) -> void:
	for chunk: Vector3i in chunks:   # drawn once per frame, however many steps come in
		_to_draw[chunk] = true
	_after_parts_changed()


func _on_replaced() -> void:
	_to_draw.clear()
	_bodies = []
	_body_parts = {}
	_show_vehicle()
	design.fixed = design.middle()
	_place = Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID
	stage.set_area(design.area)
	_backed_up = -INF
	_press = {}
	_pasting = false
	_merging = {}
	selection.clear()
	_set_tuned(null)
	ui.tools.mirror_at = design.build.get_low() + design.build.get_high() + Vector3i.ONE if design.build.get_count() > 0 else Vector3i.ONE
	ui.tools.show_mirror()
	view.show_all()
	_after_parts_changed()


## Many changes can come in one frame (from others too): what goes by all parts waits for the next one.
func _after_parts_changed() -> void:
	_bodies = []
	_body_parts = {}
	_parts_changed = true
	_refresh()


func _catch_up() -> void:
	_parts_changed = false
	if tool == Tool.LOGIC or tool == Tool.TUNE:
		_show_editable()
	_clash_wait = minf(_clash_wait, 0.15)
	if tool == Tool.LOGIC:
		ui.logic_view.refresh()
	if _tuned != null and design.id_at(_tuned).is_empty():
		_set_tuned(null)
	_show_room()
	_show_turns()
	_show_ends()
	_show_controls()
	_show_volumes()
	_show_materials()


func _show_ends() -> void:
	stage.show_ends(design.bounds(), bool(Settings.get_value("editor", "front_and_back")))


func _on_extras_changed() -> void:
	_refresh()
	_show_room()
	_show_controls()
	_show_volumes()
	if _tuned != null and ui.part_panel.visible and not ui.part_panel.report_shown:   # changed by others too
		if ui.part_panel.needs_again(design, _tuned):   # a slider panel's count changed
			ui.part_panel.show_part(design, _tuned)
		else:
			ui.part_panel.show_values(design, _tuned)


func _bodies_now() -> Array:
	if _bodies.is_empty() and design.build.get_count() > 0:
		_bodies = design.build.get_bodies()
	return _bodies


## A colour of its own for each body (the bodies tool), the main one grey: key -> Color.
func _body_colors() -> Dictionary:
	var out := {}
	var number := 0
	for body: Dictionary in _bodies_now():
		if StringName(body.kind) == &"main":
			out[float(body.key)] = MAIN_BODY
		else:
			out[float(body.key)] = body_color(number)
			number += 1
	return out


## The colour of the n-th body after the main one: a hue of its own (golden angle), also among many.
static func body_color(number: int) -> Color:
	var hue := fposmod(0.07 + number * 0.618034, 1.0)
	var saturation: float = [0.75, 0.55, 0.9][number % 3]
	var value: float = [0.95, 0.78, 0.62][(number / 3) % 3]
	return Color.from_hsv(hue, saturation, value)


func _show_vehicle() -> void:
	stage.show_all(design.build, _body_colors() if tool == Tool.BODIES else {})


func _draw_changes() -> void:
	if not _to_draw.is_empty():
		stage.show_chunks(design.build, _to_draw.keys(), _body_colors() if tool == Tool.BODIES else {})
		_to_draw.clear()


## Keeps how the saved vehicle was before it is saved over.
func _back_up(file: String) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if not file.is_empty() and now - _backed_up > VehicleLibrary.BACKUP_EVERY:
		_backed_up = now
		VehicleLibrary.back_up(file)


func undo() -> void:
	if _may_change():
		design.undo()


func redo() -> void:
	if _may_change():
		design.redo()


# ------------------------------------------------------------------ placing

## Where the chosen part would go for what is under the mouse: {at, shape, turn, body, on, side}, `body` the
## one it is put on (the turning half of a joint, if that is what is under the mouse).
func target_for(aim: Dictionary) -> Dictionary:
	var shape := PartCatalog.number_of(part)
	var side: Vector3i = aim.side
	if PartCatalog.catalog_id(part) == &"frame":   # on the edge of the glass under the mouse, or nowhere
		var on_glass := design.build.get_frame_for(aim.point) if not aim.get("floor", false) else {}
		if not on_glass.is_empty():
			var under := _part_at(aim)
			on_glass.body = int(under.get("head", 0)) if aim.moving else int(under.get("body", 0))
			return on_glass
		return {"at": aim.free, "shape": shape, "turn": _turn, "body": 0}   # refused: not on glass
	var turn := _turn_for(side)
	var setup := _setup
	var stretched := VehicleDesign.turned_box(_stretch, turn) if _stretch != Vector3i.ZERO else Vector3i.ZERO
	var size := stretched if stretched != Vector3i.ZERO else UnpBuild.get_shape_size(shape, turn, setup)
	var at: Vector3i = aim.free
	for axis in 3:
		if side[axis] < 0:
			at[axis] -= size[axis] - 1
		elif side[axis] == 0 and size[axis] > 1:   # its middle where the mouse is
			at[axis] = roundi(aim.point[axis] / VehicleDesign.GRID - size[axis] * 0.5)
	var on: Dictionary = {} if aim.get("floor", false) else _part_at(aim)
	var body := int(on.get("head", 0)) if aim.moving else int(on.get("body", 0))
	var standing := {"at": on.at, "turn": on.turn, "moving": aim.moving} if not on.is_empty() else {}   # what its images' bodies are found by
	if not on.is_empty() and not aim.moving:   # against a shaft or a wheel's hub: in line with it
		var fit := func(with: int) -> Dictionary:
			return design.build.get_shaft_fit(on.at, int(on.turn), side, aim.point, shape, _stretch, turn, _turned_by_hand, with)
		var joined: Dictionary = fit.call(setup)
		if not joined.is_empty() and setup == 0 and shape == int(on.shape) and int(on.setup) != 0:   # a crankshaft on an engine: with its cylinders, if they fit
			var with := UnpBuild.make_setup(shape, joined.turn, UnpBuild.read_setup(shape, int(on.turn), int(on.setup)))
			var grown: Dictionary = fit.call(with)
			if not grown.is_empty() and grown.turn == joined.turn and design.build.why_not(grown.at, shape, grown.turn, Vector3i.ZERO, with).is_empty():
				joined = grown
				setup = with
		if not joined.is_empty():
			return {"at": joined.at, "shape": shape, "turn": joined.turn, "setup": setup, "body": body, "on": standing, "side": side, "size": VehicleDesign.turned_box(_stretch, joined.turn) if _stretch != Vector3i.ZERO else Vector3i.ZERO}
	# On a slope: in the room the part leaves in its own cells, if this one fits there (turned as it
	# is, or unless it was turned by hand the first way that fits), the two sharing those cells.
	var front: Vector3i = aim.get("front", aim.free)
	if not on.is_empty() and front != aim.free and size == Vector3i.ONE and stretched == Vector3i.ZERO and setup == 0:
		var turns: Array = [turn] if _turned_by_hand else [turn] + Array(UnpBuild.get_turns_like(turn))
		for tried: int in turns:
			if design.build.why_not(front, shape, tried).is_empty():
				return {"at": front, "shape": shape, "turn": tried, "body": body, "on": standing}
	return {"at": at, "shape": shape, "turn": turn, "setup": setup, "body": body, "on": standing, "side": side, "size": stretched}


## The manifolds a click on `aim` puts on: one for each cylinder of the bank under the mouse, as target_for()
## gives a part. [] where there are none to put on (why_no_manifolds()).
func manifolds_for(aim: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var on: Dictionary = {} if aim.is_empty() or aim.get("floor", false) else _part_at(aim)
	if not on.is_empty() and int(UnpBuild.get_shape_info(int(on.shape)).manifold) >= 0:   # on one that is there already: beside it
		on = _engine_of_manifold(on)
	if on.is_empty():
		return out
	for one: Dictionary in design.build.get_manifolds_for(on.at, int(on.turn), aim.point, PartCatalog.number_of(part)):
		one.body = int(on.body)
		one.on = {"at": on.at, "turn": on.turn, "moving": false}
		out.append(one)
	return out


## The part the tune tool is for where it points (UnpBuild.get_part()): the engine for its manifolds.
func _tunable_at(aim: Dictionary) -> Dictionary:
	if aim.is_empty() or aim.get("floor", false):
		return {}
	var at := _part_at(aim)
	return _engine_of_manifold(at) if int(UnpBuild.get_shape_info(int(at.shape)).manifold) >= 0 else at


## The section a manifold is on, {} if it is on none.
func _engine_of_manifold(one: Dictionary) -> Dictionary:
	var size := VehicleDesign.box_of(one)
	for near: Dictionary in design.build.get_parts_in(one.at - Vector3i.ONE, one.at + size):
		if int(UnpBuild.get_shape_info(int(near.shape)).engine) >= 0:
			for on: Dictionary in design.build.get_manifolds_on([near]):
				if VehicleDesign.spot_of(on) == VehicleDesign.spot_of(one):
					return near
	return {}


static func is_manifold(id: StringName) -> bool:
	return String(PartCatalog.catalog_id(id)).begins_with("manifold_")


func _why_no_manifolds(aim: Dictionary) -> String:
	var on: Dictionary = {} if aim.is_empty() or aim.get("floor", false) else _part_at(aim)
	if not on.is_empty() and int(UnpBuild.get_shape_info(int(on.shape)).manifold) >= 0:
		on = _engine_of_manifold(on)
	if on.is_empty() or int(UnpBuild.get_shape_info(int(on.shape)).engine) < 0:
		return "Manifolds go on the cylinders of an engine."
	var layout := UnpBuild.read_setup(int(on.shape), int(on.turn), int(on.setup))
	if int(layout.cylinders) == 0:
		return "This crankshaft has no cylinders. Click it with the Tune tool and choose Edit Engine."
	if PartCatalog.catalog_id(part) == &"manifold_coolant" and not bool(layout.liquid):
		return "These cylinders are cooled by air. Edit the engine with the Tune tool to make them liquid-cooled."
	return "These cylinders have this manifold already."

## The part a ray found (or {}): with its turn, as more than one can begin in a cell.
func _part_at(aim: Dictionary) -> Dictionary:
	return design.build.get_part(aim.part, int(aim.get("turn", -1)))


## Why a part ({at, shape, turn, size?}) can't go where it says: "" if it can.
func _why_not(one: Dictionary) -> String:
	return design.build.why_not(one.at, one.shape, one.turn, one.get("size", Vector3i.ZERO), int(one.get("setup", 0)))


## Whether the building area is large enough for the vehicle with these parts too.
func _has_room(parts: Array[Dictionary]) -> bool:
	var span := _span(parts)
	return parts.is_empty() or design.has_room_for(span[0], span[1] - Vector3i.ONE)


## Two of some parts at most as far out as all of them, enough for _has_room().
static func _ends_of(parts: Array[Dictionary]) -> Array[Dictionary]:
	var span := _span(parts)
	return [{"at": span[0], "size": span[1] - span[0]}]


func _turn_for(side: Vector3i) -> int:
	var pointing: Variant = pointing_of(part)
	if _turned_by_hand or pointing == null:
		return _turn
	if PartCatalog.catalog_id(part) == &"wishbone":   # its spring stays above it
		for turn: int in [_turn] + Array(UnpBuild.get_turns_like(_turn)):
			var basis := UnpBuild.get_turn_basis(turn)
			if (basis * Vector3(pointing)).round() == Vector3(side) and basis.y.y > 0.9:
				return turn
		return _turn
	return UnpBuild.turn_toward(pointing, side, _turn)


## Which way a part points (POINTING), so that it stands on what it is put on; null if it doesn't.
## Every pipe and junction points along its first way (-z goes into the face).
static func pointing_of(id: StringName) -> Variant:
	id = PartCatalog.catalog_id(id)
	if POINTING.has(id):
		return POINTING[id]
	if PartCatalog.family_of(id) in [&"pipe_small", &"pipe_large"]:
		return Vector3i.BACK
	return null


## The mirrors that are on, as UnpBuild takes them (get_images() and what follows): 1 x, 2 y, 4 z.
func _mirrors() -> int:
	var on: Array = ui.tools.mirror
	return int(on[0]) | int(on[1]) << 1 | int(on[2]) << 2


## The same part on the other sides of the mirrors, itself first. Parts are {at, shape, turn, …}.
## The n-th is always across the same mirrors; some may be in one place.
func mirrored(one: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.assign(UnpBuild.get_images(one, _mirrors(), ui.tools.mirror_at))
	return out


## Which of some parts can go where they are, each with its mirror images or not at all: {parts: those that
## go in, refused: those that don't (and their images), left_out: how many of `parts` that are, why: what is
## in the way of the first}. An image that is there already stops nothing.
func _placeable(parts: Array[Dictionary]) -> Dictionary:
	var out: Array[Dictionary] = []
	var refused: Array[Dictionary] = []
	var why := ""
	var left_out := 0
	var first: Dictionary = _press.get("target", parts[0])
	var bodies := design.build.get_mirrored_bodies(first, first.get("on", {}), first.get("side", Vector3i.ZERO), _mirrors(), ui.tools.mirror_at)
	var groups := parts.map(mirrored)
	var fits := design.build.get_placing(groups)
	if design.area != Vector3i.ONE * VehicleDesign.AREA:   # (the largest is as far as a build reaches)
		var so_far: Array[Dictionary] = []
		for i in groups.size():
			if _has_room(so_far + groups[i]):
				so_far = _ends_of(so_far + groups[i])
			else:
				fits[i] = PackedStringArray([NO_AREA] + Array(fits[i]).slice(1))
	for i in groups.size():
		var fit: PackedStringArray = fits[i]
		var group: Array[Dictionary] = groups[i]
		if fit[0] == "there" and parts.size() == 1:
			fit[0] = _why_not(parts[0])
		if Array(fit).all(func(said: String) -> bool: return said.is_empty() or said == "there"):
			for k in group.size():
				if fit[k].is_empty():
					group[k].body = bodies[k]
					out.append(group[k])
			continue
		if parts.size() > 1 and not Array(fit).any(func(said: String) -> bool: return not said in ["", "there", "alone", "own"]):
			continue   # a drag that goes on past the mirror: its other side is made already
		left_out += 1
		for k in group.size():
			if fit[k] != "there":
				refused.append(group[k])
			if why.is_empty() and not fit[k] in ["", "there", "alone"]:
				why = "It would run into its own mirror image." if fit[k] == "own" else fit[k] if k == 0 else "On the other side of the mirror: %s" % fit[k]
	return {"parts": out, "refused": refused, "left_out": left_out, "why": why if not why.is_empty() else "There is no room for this part here."}


## Places parts that fit (_placeable()) in one step, in the paint and material chosen.
func _place_parts(parts: Array[Dictionary]) -> void:
	var color := ui.tools.color
	var material := ui.tools.made_of
	design.edit(func(build: UnpBuild) -> void:
		for one in parts:
			if build.place(one.at, one.shape, one.turn, int(one.get("body", 0)), 0, color, one.get("size", Vector3i.ZERO), int(one.get("setup", 0))) and material != 0:
				build.set_material(one.at, material, one.turn))
	if not _program.is_empty() and _may_change_extras():   # chosen from the Processors tab
		for one in parts:
			var id := PartCatalog.id_of(one.shape)
			if LogicKeys.is_processor(id):
				var key: Vector3i = one.at + UnpBuild.get_shape_key(one.shape, one.turn, Vector3i.ZERO)
				design.set_setting(key, &"name", str(_program.name).substr(0, VehicleDesign.most_name(id)))
				design.set_setting(key, &"code", _program.code)
				design.set_setting(key, &"inputs", _program.inputs)


## One part where a click on `aim` puts it, with its mirror images.
func place_on(aim: Dictionary) -> void:
	if aim.is_empty():
		return
	var wanted: Array[Dictionary] = []
	if is_manifold(part):
		wanted = manifolds_for(aim)
	else:
		wanted.append(target_for(aim))
	if wanted.is_empty():
		ui.say(_why_no_manifolds(aim))
		return
	var found := _placeable(wanted)
	if found.parts.is_empty():
		ui.say(found.why)
	else:
		_place_parts(found.parts)


## What is under the mouse, or for an empty vehicle the floor of the area: there it can begin.
func _find_aim(point: Vector2) -> Dictionary:
	var ray := _ray(point)
	var hit := design.build.cast(ray[0], ray[1], _tunable_shapes() if tool == Tool.TUNE else PackedInt32Array())
	if tool == Tool.PAINT:   # a control's knob, frame or lens, in front of its part (ControlLook)
		var piece := stage.control_hit(ray[0], ray[1])
		var part := {} if piece.is_empty() else design.build.get_part(piece.at)
		if not part.is_empty() and (hit.is_empty() or piece.distance < float(hit.distance)):
			var from := int(UnpBuild.get_shape_info(part.shape).get("decor_from", 0))
			var at: Vector3 = ray[0] + ray[1] * float(piece.distance)
			return {"part": piece.at, "turn": int(part.turn), "paint": from + int(piece.slot) - 1, "decor": true, "moving": false, "point": at,
				"normal": -ray[1], "distance": piece.distance, "side": Vector3i.UP, "free": piece.at + Vector3i.UP, "front": piece.at}
	if not hit.is_empty() or design.build.get_count() > 0 or ray[1].y >= -0.01:
		return hit
	var at: Vector3 = ray[0] + ray[1] * (-ray[0].y / ray[1].y)
	var cell := Vector3i((at / VehicleDesign.GRID).floor())
	return {"part": Vector3i(cell.x, -1, cell.z), "free": Vector3i(cell.x, 0, cell.z), "front": Vector3i(cell.x, 0, cell.z),
		"side": Vector3i.UP, "paint": 0, "moving": false, "point": at, "normal": Vector3.UP, "distance": ray[0].distance_to(at), "floor": true}


## The shapes of parts that have options: the tune tool goes through all others.
static func _tunable_shapes() -> PackedInt32Array:
	if _tunable.is_empty():
		for id: StringName in PartCatalog.PARTS:
			if VehicleDesign.is_tunable(id) or is_manifold(id):   # (a manifold is for its engine)
				_tunable.append(PartCatalog.number_of(id))
	return _tunable


## The parts in the box two of them span (or just the one), and what is where their mirror images would be,
## whatever it is (UnpBuild.get_reached()); `inside`: only what is all inside there.
func parts_between(from: Dictionary, to: Dictionary, inside := false) -> Array[Dictionary]:
	var box := _box_of(from, to)
	var parts: Array = [from] if VehicleDesign.spot_of(from) == VehicleDesign.spot_of(to) else design.build.get_parts_in(box[0], box[1] - Vector3i.ONE)
	return design.build.get_reached(parts, _mirrors(), ui.tools.mirror_at, inside)


## The cells two parts span: [low, high (the first one outside)].
func _box_of(from: Dictionary, to: Dictionary) -> Array[Vector3i]:
	var from_end: Vector3i = from.at + VehicleDesign.box_of(from)
	var to_end: Vector3i = to.at + VehicleDesign.box_of(to)
	return [(from.at as Vector3i).min(to.at), from_end.max(to_end)]


## The material tool: the parts are made of `material` (PartCatalog.MATERIALS), in one step.
func set_materials(parts: Array[Dictionary], material: int) -> void:
	if parts.is_empty():
		return
	design.edit(func(build: UnpBuild) -> void:
		for one in parts:
			build.set_material(one.at, material, one.turn))


## Ctrl + click with the material tool: it takes the material of the part under the mouse.
func pick_material() -> void:
	if _aim.is_empty() or _aim.get("floor", false):
		return
	ui.tools.set_made_of(int(_part_at(_aim).get("material", 0)))
	refresh_tools()


## Parts to delete and the manifolds on those of them that are engines: nothing holds those after.
func _with_manifolds(parts: Array[Dictionary]) -> Array[Dictionary]:
	var sections := parts.filter(func(one: Dictionary) -> bool: return LogicPorts.is_engine(PartCatalog.id_of(int(one.shape))))
	if sections.is_empty():
		return parts
	var out := parts.duplicate()
	var has := {}
	for one in parts:
		has[VehicleDesign.spot_of(one)] = true
	for one: Dictionary in design.build.get_manifolds_on(sections):
		if not has.has(VehicleDesign.spot_of(one)):
			out.append(one)
	return out


func delete_parts(parts: Array[Dictionary]) -> void:
	if parts.is_empty():
		return
	design.edit(func(build: UnpBuild) -> void:
		for one in parts:
			build.remove(one.at, one.turn))


# ------------------------------------------------------------------ stretching

## A click with the stretch tool: on a flat side of the chosen part, the start of dragging it; on
## another part, that one is chosen; on nothing, the chosen one is let go.
func _press_stretch(point: Vector2) -> void:
	_check_stretched()
	var side := _stretch_side(_stretch_aim(point))
	if side >= 0:
		if not _may_change():
			return
		var axis := side / 2
		_press = {"stretch": side, "start": _along(point, _side_middle(_stretching, side), axis), "to_at": _stretching.at, "to_size": _stretching.size}
		return
	if _aim.is_empty() or _aim.get("floor", false):
		_choose_stretched({})
		return
	var one := _part_at(_aim)
	if one.is_empty() or (not _stretching.is_empty() and VehicleDesign.spot_of(one) == VehicleDesign.spot_of(_stretching)):
		return
	if not bool(UnpBuild.get_shape_info(int(one.shape)).stretchy):
		ui.say("%s can't be stretched: only blocks, wedges, corners, pyramids, panels, glass, straight pipes and shafts, gearboxes, axles and wheels can." % PartCatalog.title_of(PartCatalog.id_of(int(one.shape))))
		return
	_choose_stretched(one)


func _choose_stretched(one: Dictionary) -> void:
	_stretching = one
	_press = {}
	_set_alone()
	_show_editable()
	refresh_tools()


func _set_alone() -> void:
	_stretch_alone.clear()
	if not _stretching.is_empty():
		_stretch_alone.place(_stretching.at, _stretching.shape, _stretching.turn, 0, 0, 0xFFFFFF, _stretching.size)


## What the mouse is on of the chosen part alone, as if the rest weren't there: {} if nothing.
func _stretch_aim(point: Vector2) -> Dictionary:
	if _stretching.is_empty():
		return {}
	var ray := _ray(point)
	return _stretch_alone.cast(ray[0], ray[1])


## The chosen part as it is now, or none if it is gone (undone, or changed by somebody else).
func _check_stretched() -> void:
	if _stretching.is_empty():
		return
	var now := design.build.get_part(_stretching.at, int(_stretching.turn))
	if now.is_empty() or now.shape != _stretching.shape:
		_choose_stretched({})
	elif now != _stretching:
		_stretching = now
		_set_alone()
		_show_editable()


## Which side of the chosen part's box (0..5: -x, +x, -y, +y, -z, +z) the face under the mouse lies
## on, if it can be dragged: -1 if none.
func _stretch_side(aim: Dictionary) -> int:
	if _stretching.is_empty() or aim.is_empty() or aim.get("floor", false) or aim.part != _stretching.at or int(aim.get("turn", -1)) != int(_stretching.turn):
		return -1
	var normal: Vector3 = aim.normal
	var low: Vector3i = _stretching.at
	var size: Vector3i = _stretching.size
	for axis in 3:
		if absf(normal[axis]) < 0.999:
			continue
		var side := axis * 2 + (1 if normal[axis] > 0.0 else 0)
		var plane := float(low[axis] + (size[axis] if side % 2 == 1 else 0))
		if absf((aim.point as Vector3)[axis] / VehicleDesign.GRID - plane) > 0.01:
			return -1   # a flat face, but not on a side of its box (inside a light, say)
		for cells: int in [2, -2]:   # some grow two cells at a time (an axle)
			if UnpBuild.get_dragged_box(int(_stretching.shape), int(_stretching.turn), low, size, side, cells)[1] != size:
				return side
		return -1
	return -1


## The middle of a side of a part's box, metres.
static func _side_middle(one: Dictionary, side: int) -> Vector3:
	var low := Vector3(one.at as Vector3i)
	var size := Vector3(one.size as Vector3i)
	var middle := low + size * 0.5
	middle[side / 2] = low[side / 2] + (size[side / 2] if side % 2 == 1 else 0.0)
	return middle * VehicleDesign.GRID


## The outline of a side of a part's box, as pairs of points (metres), for EditorStage.show_face_lines().
static func _side_lines(one: Dictionary, side: int) -> PackedVector3Array:
	var axis := side / 2
	var a := (axis + 1) % 3
	var b := (axis + 2) % 3
	var low := Vector3(one.at as Vector3i)
	var size := Vector3(one.size as Vector3i)
	var corners: Array[Vector3] = []
	for k in 4:
		var p := low
		p[axis] += size[axis] if side % 2 == 1 else 0.0
		p[a] += size[a] if k == 1 or k == 2 else 0.0
		p[b] += size[b] if k >= 2 else 0.0
		corners.append(p * VehicleDesign.GRID)
	var out := PackedVector3Array()
	for k in 4:
		out.append(corners[k])
		out.append(corners[(k + 1) % 4])
	return out


## Dragging a side: the box it would have, whole cells along that side's axis (UnpBuild.get_dragged_box():
## wheels and axles grow at the other sides too).
func _drag_stretch(point: Vector2) -> void:
	var side: int = _press.stretch
	var axis := side / 2
	var cells := roundi((_along(point, _side_middle(_stretching, side), axis) - float(_press.start)) / VehicleDesign.GRID)
	var box := UnpBuild.get_dragged_box(int(_stretching.shape), int(_stretching.turn), _stretching.at, _stretching.size, side, cells if side % 2 == 1 else -cells)
	_press.to_at = box[0]
	_press.to_size = box[1]


## Why the chosen part can't have that box ("" if it can), with its mirror images.
func _stretch_problem(at: Vector3i, size: Vector3i) -> String:
	var pairs := _stretch_pairs(at, size)
	var would: Array[Dictionary] = []
	would.assign(pairs.map(func(pair: Array) -> Dictionary: return pair[1]))
	if not _has_room(would):
		return NO_AREA
	for pair in pairs:
		var problem := design.build.why_not_reshape(pair[0].at, int(pair[0].turn), pair[1].at, pair[1].size)
		if not problem.is_empty():
			return problem
	return ""


## The chosen part and its mirror images that are there, each as [as it is, as it would be].
## Two images can't be stretched into each other: those are left out.
func _stretch_pairs(at: Vector3i, size: Vector3i) -> Array:
	var now := _stretching.duplicate()
	now.at = at
	now.size = size
	var was := mirrored(_stretching)
	var will := mirrored(now)
	var out: Array = [[was[0], will[0]]]
	for i in range(1, was.size()):
		var there := _same_as(was[i])
		if not there.is_empty() and not out.any(func(pair: Array) -> bool: return VehicleDesign.spot_of(pair[0]) == VehicleDesign.spot_of(there)):
			out.append([there, will[i]])
	return out


## The part that is there and looks and works as `one` would, however it is turned: {} if there is none.
func _same_as(one: Dictionary) -> Dictionary:
	for there: Dictionary in design.build.get_parts_in(one.at, one.at):
		if there.at == one.at and there.shape == one.shape and there.size == VehicleDesign.box_of(one) \
				and UnpBuild.get_same_turn(there.shape, there.turn) == UnpBuild.get_same_turn(one.shape, one.turn):
			return there
	return {}


## Gives the chosen part (and its mirror images) that box, if it can have it.
func _stretch_to(at: Vector3i, size: Vector3i) -> void:
	if _stretching.is_empty() or (at == _stretching.at and size == _stretching.size):
		return
	var problem := _stretch_problem(at, size)
	if not problem.is_empty():
		ui.say(problem)
		return
	var pairs := _stretch_pairs(at, size)
	if pairs.size() > 1:   # mirror images, each fine alone, may meet: tried on a copy first
		var test := UnpBuild.new()
		if not test.take_bytes(design.build.to_bytes()) or not pairs.all(func(pair: Array) -> bool:
				return test.reshape(pair[0].at, int(pair[0].turn), pair[1].at, pair[1].size)):
			ui.say("Its mirror images would meet.")
			return
	design.edit(func(build: UnpBuild) -> void:
		for pair: Array in pairs:
			build.reshape(pair[0].at, int(pair[0].turn), pair[1].at, pair[1].size))
	if design.build.get_part(at, int(_stretching.turn)).is_empty():
		ui.say("It can't be stretched that way.")
		return
	_stretching = design.build.get_part(at, int(_stretching.turn))
	_set_alone()
	_show_editable()
	ui.say("%d by %d by %d blocks." % [size.x, size.y, size.z])


# ------------------------------------------------------------------ paint

func paint_at(aim: Dictionary) -> void:
	if not aim.is_empty() and not aim.get("floor", false):
		design.edit(_paint.bind(_part_at(aim), aim.paint, _paint_way(aim)))


## Which way the face looks that is painted (a colour can be of several): zero for a control's own colours,
## which no face has.
static func _paint_way(aim: Dictionary) -> Vector3:
	return Vector3.ZERO if aim.get("decor", false) else aim.get("normal", Vector3.ZERO)


## A face and those on the other sides of the mirrors that are painted with it: [[at, paint, turn], …].
func _mirrored_faces(at: Vector3i, paint: int, turn: int, way: Vector3) -> Array:
	return design.build.get_mirrored_faces(at, paint, turn, way, _mirrors(), ui.tools.mirror_at)


func _paint(build: UnpBuild, one: Dictionary, paint: int, way: Vector3) -> void:
	var color := ui.tools.color
	var scope := ui.tools.scope
	if scope == "plane" and build.get_plane_faces(one.at, paint, one.turn).is_empty():
		scope = ""   # a control's own colour (no face has it): just that
	match scope:
		"outside":
			build.paint_outside(color)
		"all":
			build.paint_all(color)
		"same":
			build.replace_color(one.paint[paint], color)
		"plane":
			for face: Array in build.get_plane_faces(one.at, paint, one.turn):
				for image: Array in _mirrored_faces(face[0], face[1], face[2], way):
					build.set_paint(image[0], image[1], color, image[2])
		_:
			for image: Array in _mirrored_faces(one.at, paint, one.turn, way):
				build.set_paint(image[0], image[1], color, image[2])


## The colour of the face under the mouse becomes the paint: of the paint tool, of what is placed,
## and of the pictures of parts in the inventory and the hotbar.
func pick_color() -> void:
	if _aim.is_empty() or _aim.get("floor", false):
		return
	var paints: PackedInt32Array = _part_at(_aim).paint
	if _aim.paint >= 0 and _aim.paint < paints.size():
		ui.tools.set_color(paints[_aim.paint])
		ui.tools.keep_color()
		ui.tools.changed.emit()
		ui.say("Color #%06X" % paints[_aim.paint])


## The part under the mouse becomes the one to place, turned as it is (unless it turns by itself to
## stand on what it is put on), whether or not it is on the hotbar.
func pick_part() -> void:
	if _aim.is_empty() or _aim.get("floor", false):
		return
	var one := _part_at(_aim)
	var id := PartCatalog.id_of(int(one.shape))
	if id.is_empty():
		return
	choose_part(id)
	if pointing_of(id) == null:
		_turn = int(one.turn)
		_turned_by_hand = true
	ui.show_readout(id)
	if LogicPorts.is_engine(id):
		_setup = int(one.setup)
	if bool(one.stretched):   # placed as it is stretched, however it is turned
		_stretch = VehicleDesign.own_box_of(one)
		var box := VehicleDesign.box_of(one)
		ui.say("Placing it stretched: %d by %d by %d blocks. Choose it again from the parts for its own size." % [box.x, box.y, box.z])


# ------------------------------------------------------------------ turning parts

## J, K and L: a quarter round x, y or z (of the vehicle); Shift the other way.
func turn_part(axis: int, back: bool) -> void:
	if tool == Tool.SELECT and _pasting:
		var middle := _paste_low * 2 + selection.clip_size   # (twice: the middle of the box stays)
		selection.turn_clipboard(axis, back)
		_float_paste((middle - selection.clip_size) / 2)
		return
	if not _aim.is_empty():   # from how it is shown
		_turn = _turn_for(_aim.side)
	var way: Vector3 = [Vector3.RIGHT, Vector3.UP, Vector3.BACK][axis]
	_turn = BuildSelection.turned(_turn, Basis(way, PI / 2 * (-1.0 if back else 1.0)))
	_turned_by_hand = true


## U, I and O: the part (or what is pasted) mirrored along x, y or z.
func flip_part(axis: int) -> void:
	if tool == Tool.SELECT and _pasting:
		selection.mirror_clipboard(axis)
		_float_paste(_paste_low)
		return
	if not _aim.is_empty():
		_turn = _turn_for(_aim.side)
	var shape := PartCatalog.number_of(part)
	var box := VehicleDesign.turned_box(_stretch, _turn)   # a mirror image takes up the same box
	_turn = UnpBuild.get_mirrored_turn(shape, _turn, axis)
	if _stretch != Vector3i.ZERO:
		_stretch = VehicleDesign.own_box_of({"shape": PartCatalog.number_of(part), "turn": _turn, "size": box})
	_turned_by_hand = true
	refresh_tools()


func choose_part(id: StringName) -> void:
	if not PartCatalog.PARTS.has(PartCatalog.catalog_id(id)) or PartCatalog.number_of(id) < 0:
		return
	_program = {}
	_stretch = Vector3i.ZERO
	_setup = 0
	if id != part:
		if PLACED_FLIPPED.has(id):
			_turn = flipped_turn()
		elif PLACED_FLIPPED.has(part):
			_turn = 0
		part = id
		_turned_by_hand = false
	set_tool(Tool.PLACE)


## Half round z: how PLACED_FLIPPED parts are first placed.
static func flipped_turn() -> int:
	return BuildSelection.turned(0, Basis(Vector3.BACK, PI))


## A preset or saved processor (ProcessorLibrary) from the parts: processors placed get its name, code
## and inputs until another part is chosen.
func choose_program(data: Dictionary) -> void:
	var size: StringName = data.get("size", &"")
	choose_part(size if LogicKeys.is_processor(size) else &"processor")
	_program = data
	ui.say("Processors placed now get \"%s\"." % data.name)


func choose_slot(number: int) -> void:
	var id := ui.slot_part(number)
	if id.is_empty():
		ui.say("This slot is empty. %s opens the parts." % InputActions.text(&"editor_inventory"))
	else:
		choose_part(id)
		ui.show_readout(id)


static func put_in_slot(number: int, id: StringName) -> void:
	var bar: Array = (Settings.get_value("editor", "hotbar") as Array).duplicate()
	bar.resize(SLOTS)
	bar[number] = str(id)
	Settings.set_value("editor", "hotbar", bar)


# ------------------------------------------------------------------ tools

func set_tool(to: Tool) -> void:
	var was := tool
	tool = to
	paint_menu = to == Tool.PAINT or (paint_menu and to in [Tool.PLACE, Tool.DELETE])
	_press = {}
	if _pasting:   # (what was being pasted isn't)
		selection.low = _paste_was[0]
		selection.high = _paste_was[1]
	_pasting = false
	_merging = {}
	_stretching = {}
	ui.logic_view.cancel()
	_tuned = null
	_show_room()
	ui.part_panel.close()
	if was != to and (was == Tool.BODIES or to == Tool.BODIES):
		_show_vehicle()
	_show_editable()
	ui.logic_view.visible = to == Tool.LOGIC
	if to == Tool.LOGIC:
		ui.logic_view.refresh()
	stage.set_active_body(-1.0)
	if to != Tool.PLACE:
		ui.close_panels()
	_show_turns()
	_volume_under = -1
	_volume_chosen = null
	_show_volumes()
	_show_materials()
	refresh_tools()


## A tool's button or key: it is chosen, or if it is in use put away (back to placing). The mirror's opens
## and closes its menu and leaves the tool as it is; the paint tool's closes the colors where they are open.
func toggle_tool(which: int) -> void:
	if which == EditorToolPanel.MIRROR:
		mirror_menu = not mirror_menu
		if mirror_menu:
			ui.close_panels()
		refresh_tools()
	elif which == Tool.PAINT and paint_menu:
		paint_menu = false
		if tool == Tool.PAINT:
			set_tool(Tool.PLACE)
		refresh_tools()
	else:
		set_tool(Tool.PLACE if tool == which else which as Tool)


func _close_colors() -> void:
	paint_menu = false
	refresh_tools()


## The settings or the people at the top right are opened: no tool menu beside them.
func close_tool_menus() -> void:
	mirror_menu = false
	if tool != Tool.PLACE and tool != Tool.DELETE:
		set_tool(Tool.PLACE)
	_close_colors()


## The part whose options the panel on the left shows, or null.
## With the logic and tune tools the vehicle is see-through, apart from the parts that can be linked
## (logic) or have options (tune).
func _show_editable() -> void:
	var on := tool == Tool.LOGIC or tool == Tool.TUNE or tool == Tool.VOLUMES or (tool == Tool.STRETCH and not _stretching.is_empty())
	var cells: Array[Dictionary] = []
	var build := design.build
	if tool == Tool.STRETCH:
		if on:
			cells.append(_stretching)
	elif on and build.get_count() > 0:
		for part: Dictionary in build.get_parts_in(build.get_low(), build.get_high()):
			var id := PartCatalog.id_of(part.shape)
			var editable := LogicPorts.has_ports(id) if tool == Tool.LOGIC else VehicleDesign.is_tunable(id) or is_manifold(id)
			if editable and cells.size() < EditorStage.MOST_MARKED:
				cells.append(part)
	stage.set_see_through(on, build, cells, tool == Tool.TUNE)


func _set_tuned(cell: Variant) -> void:
	_tuned = cell
	_show_room()
	if cell == null:
		if tool == Tool.TUNE:
			ui.part_panel.close()
	else:
		_tuned = design.engine_cell(cell)   # (an engine: any part of it is the whole)
		ui.part_panel.show_part(design, _tuned)


## The room a tuned wheel needs, or those of a tuned axle or suspension arm.
func _show_room() -> void:
	stage.show_room(design.build.get_wheel_room(design.settings, _tuned) if tool == Tool.TUNE and _tuned != null and design.id_at(_tuned) in [&"wheel", &"leaf_axle", &"wishbone"] else {})


## The processor's own page (ProcessorPage): what it gives back goes onto the part when it closes.
func open_processor(cell: Vector3i) -> void:
	if _is_busy() or not LogicKeys.is_processor(design.id_at(cell)):
		return
	var page := ProcessorPage.new()
	page.setup(design, cell, design.locked)
	page.resize = resize_processor
	page.resize_cost = processor_resize_cost
	page.finished.connect(func(result: Dictionary) -> void:
		if not LogicKeys.is_processor(design.id_at(cell)) or not _may_change_extras():
			return
		var title: String = result.name
		if not title.is_empty() and title != design.name_of(cell):
			design.set_setting(cell, &"name", title)
		if result.code != str(design.get_setting(cell, &"code")):
			design.set_setting(cell, &"code", result.code)
		if result.get("layout", {}) != design.get_setting(cell, &"layout"):
			design.set_setting(cell, &"layout", result.layout)
		if not (result.inputs as Array).is_empty() or design.has_own_inputs(cell):
			set_inputs(cell, result.inputs, result.slots)
		else:
			var unused: PackedStringArray = result.unlink   # the code doesn't take them
			unused.reverse()                                 # the last first: the others move up
			for input in unused:
				design.apply_extra(["link", input, ""])
			if not unused.is_empty():
				ui.say("%d %s the code doesn't use %s unlinked." % [unused.size(), "input" if unused.size() == 1 else "inputs", "was" if unused.size() == 1 else "were"])
		_set_tuned(cell))
	ui.add_child(page)
	_dialog = page


## The engine's own page (EnginePage): which cylinders it has. It changes the vehicle when Apply is pressed.
func open_engine(cell: Vector3i) -> void:
	if _is_busy() or design.engine_at(cell).is_empty():
		return
	var page := EnginePage.new()
	page.setup(design, cell, design.locked)
	page.closed.connect(func() -> void:
		if not design.id_at(cell).is_empty():
			_set_tuned(cell))
	ui.add_child(page)
	_dialog = page


## Gives a processor its own inputs ([[name, description], …], [] for none: named after what is
## linked), each keeping what was linked to the input it was (`slots`, from 1; 0 for a new one).
func set_inputs(cell: Vector3i, inputs: Array, slots: Array) -> void:
	var old := design.processor_inputs(cell)
	var same := design.own_inputs(cell) == inputs and slots.size() == inputs.size()
	for i in slots.size():
		same = same and int(slots[i]) == i + 1
	if same:
		return
	for slot in range(LogicKeys.MOST_INPUTS, 0, -1):   # the last first: nothing moves up
		if design.links.has(LogicKeys.input(cell, slot)):
			design.apply_extra(["link", LogicKeys.input(cell, slot), ""])
	design.set_setting(cell, &"inputs", inputs)
	if inputs.is_empty():   # what was linked, one after another
		var number := 1
		for from in old:
			if not from.is_empty():
				design.apply_extra(["link", LogicKeys.input(cell, number), from])
				number += 1
		return
	for i in mini(slots.size(), design.own_inputs(cell).size()):
		var slot := int(slots[i])
		if slot >= 1 and slot <= old.size() and not old[slot - 1].is_empty():
			design.apply_extra(["link", LogicKeys.input(cell, i + 1), old[slot - 1]])


## Makes the processor that begins at `cell` another size (a larger one: parts where it grows are
## removed), keeping where it begins, its turn, paint, options and links. False if it can't be.
func resize_processor(cell: Vector3i, size: StringName) -> bool:
	var one := design.build.get_part(cell)
	if design.locked or one.is_empty() or one.at != cell or not LogicKeys.is_processor(design.id_at(cell)) or not LogicKeys.is_processor(size):
		return false
	var shape := PartCatalog.number_of(size)
	var turn := int(one.turn)
	var test := UnpBuild.new()   # tried on a copy first, so nothing changes if it can't be
	if not test.take_bytes(design.build.to_bytes()):
		return false
	_clear_for_processor(test, cell, UnpBuild.get_shape_size(shape, turn))
	if not test.why_not(cell, shape, turn).is_empty():
		return false
	var paint: PackedInt32Array = one.paint
	design.edit(func(build: UnpBuild) -> void:
		_clear_for_processor(build, cell, UnpBuild.get_shape_size(shape, turn))
		build.place(cell, shape, turn, int(one.body), int(one.get("head", 0)), paint[0] if not paint.is_empty() else 0xFFFFFF)
		for i in mini(paint.size(), UnpBuild.get_shape_paints(shape)):
			build.set_paint(cell, i, paint[i])
		build.set_material(cell, int(one.get("material", 0))))
	return design.id_at(cell) == size


## How many other parts making the processor at `cell` that size would delete (where it grows), or -1
## if it can't be made that size there.
func processor_resize_cost(cell: Vector3i, size: StringName) -> int:
	var one := design.build.get_part(cell)
	if design.locked or one.is_empty() or one.at != cell or not LogicKeys.is_processor(design.id_at(cell)) or not LogicKeys.is_processor(size):
		return -1
	var shape := PartCatalog.number_of(size)
	var test := UnpBuild.new()
	if not test.take_bytes(design.build.to_bytes()):
		return -1
	var before := test.get_count()
	_clear_for_processor(test, cell, UnpBuild.get_shape_size(shape, int(one.turn)))
	if not test.why_not(cell, shape, int(one.turn)).is_empty():
		return -1
	return before - test.get_count() - 1   # (less the processor itself)


## Removes the processor at `cell` and every part in the cells from it `span` across.
static func _clear_for_processor(build: UnpBuild, cell: Vector3i, span: Vector3i) -> void:
	build.remove(cell)
	for x in span.x:
		for y in span.y:
			for z in span.z:
				for tries in 32:   # cells can be shared
					var there := build.get_part(cell + Vector3i(x, y, z))
					if there.is_empty():
						break
					build.remove(there.at, there.turn)


## From the tune panel: an option of a part. (Only of that one, whatever mirrors are on.)
func change_setting(cell: Vector3i, setting: StringName, value: Variant) -> void:
	if _may_change_extras():
		if LogicPorts.is_engine(design.id_at(cell)):
			design.set_engine(cell, setting, value)
		else:
			design.set_setting(cell, setting, value)
	else:
		ui.part_panel.show_part(design, cell)


func set_primary(body: Dictionary, on: bool) -> void:
	if not _may_change():
		return
	var joint: Vector3i = body.joint
	var turn := int(body.joint_turn)
	var flags := int(design.build.get_part(joint, turn).get("flags", 0))
	design.edit(func(build: UnpBuild) -> void:
		build.set_flags(joint, (flags | PRIMARY) if on else (flags & ~PRIMARY), turn))
	ui.say("Body is primary: it collides with everything." if on else "Body is secondary: it collides with nothing.")


## The chosen body's parts go to `target` (or the target's to the main body, if the chosen one is
## it). False, with the reason said, if that can't be.
func _merge_into(target: Dictionary) -> bool:
	var from := _merging
	var why := design.build.why_not_merge(int(from.id), int(target.id))
	if not why.is_empty():
		ui.say(why)
		return false
	_merging = {}
	var into_main := StringName(target.kind) == &"main" or StringName(from.kind) == &"main"
	design.edit(func(build: UnpBuild) -> void:
		build.merge_bodies(int(from.id), int(target.id))
		if into_main:
			return
		# Primary or secondary as the body chosen first is (a loose one counts as primary).
		for body: Dictionary in build.get_bodies():
			if int(body.id) == int(target.id) and StringName(body.kind) in [&"servo", &"hinge", &"carriage"]:
				var flags := int(build.get_part(body.joint, int(body.joint_turn)).get("flags", 0))
				build.set_flags(body.joint, (flags | PRIMARY) if bool(from.primary) else (flags & ~PRIMARY), int(body.joint_turn)))
	ui.say("Merged into the main body." if into_main else "Merged.")
	ui.part_panel.close()
	return true


## The parts of a body, its joints' turning halves with them (for the outline of a whole body).
func _parts_of_body(id: int) -> Array[Dictionary]:
	if not _body_parts.has(id):
		var found: Array[Dictionary] = []
		var build := design.build
		if build.get_count() > 0:
			for part: Dictionary in build.get_parts_in(build.get_low(), build.get_high()):
				if (int(part.body) == id or int(part.get("head", 0)) == id) and found.size() < EditorStage.MOST_MARKED:
					found.append(part)
		_body_parts[id] = found
	return _body_parts[id]


# ------------------------------------------------------------------ the report

## The vehicle report on the left: what the vehicle is made of, and what it takes in the world. The
## figures of the world (triangles, collision boxes, mass) are worked out on a copy, in the
## background.
func show_report() -> void:
	if ui.part_panel.report_shown and ui.part_panel.visible:
		ui.part_panel.close()
		return
	_set_tuned(null)
	var lines := _report_lines()
	lines.append("Working out the rest…")
	ui.part_panel.show_text("Vehicle Report", lines)
	if design.build.get_count() == 0:
		ui.part_panel.show_text("Vehicle Report", _report_lines())
		return
	var bytes := Vehicle.pack(design.build.to_bytes())
	var asked := design.build.get_fingerprint()
	var fills := VehicleDesign.fills_of(design.extras().settings)
	var job := {}
	var task := WorkerThreadPool.add_task(func() -> void: job.merge(Vehicle.bake(bytes, fills)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	if not ui.part_panel.report_shown or not ui.part_panel.visible or design.build.get_fingerprint() != asked:
		return
	var baked: UnpBakedVehicle = job.get("baked")
	lines = _report_lines()
	if baked != null:
		var triangles := 0
		var solids := 0
		var mass := 0.0
		for i in baked.get_body_count():
			var arrays := baked.get_mesh(i)
			if not arrays.is_empty():
				var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
				triangles += (indices.size() if not indices.is_empty() else (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
			var body := baked.get_body(i)
			solids += int(body.solids)
			mass += float(body.mass)
		lines.append("Triangles in the world: %d" % triangles)
		lines.append("Collision boxes: %d" % solids)
		if baked.get_filled() > 0:
			lines.append("Filled spaces: %d" % baked.get_filled())
		lines.append("Mass: %.0f kg" % mass)
	ui.part_panel.show_text("Vehicle Report", lines)


func _report_lines() -> PackedStringArray:
	var build := design.build
	var lines: PackedStringArray = []
	var count := build.get_count()
	lines.append("Parts: %d" % count)
	var cells := build.get_high() - build.get_low() + Vector3i.ONE if count > 0 else Vector3i.ZERO
	lines.append("Size: %s" % VehicleEditorUi.size_text(cells))
	var kinds := {&"servo": 0, &"hinge": 0, &"carriage": 0, &"loose": 0}
	var volume := 0.0
	for body: Dictionary in _bodies_now():
		if kinds.has(StringName(body.kind)):
			kinds[StringName(body.kind)] += 1
		volume += float(body.volume)
	var bodies := _bodies_now().size() if count > 0 else 0
	lines.append("Physics bodies: %d (%d on servos, %d on hinges, %d on carriages, %d loose)" % [bodies, kinds[&"servo"], kinds[&"hinge"], kinds[&"carriage"], kinds[&"loose"]])
	lines.append("Volume: %.2f m³   Mass: %s" % [volume, PartCatalog.mass_text(float(build.get_mass().mass))])
	var spaces := build.get_volumes()
	if not spaces.is_empty():
		var space := 0.0
		for one: Dictionary in spaces:
			space += float(one.space)
		lines.append("Closed spaces: %d (%.2f m³)" % [spaces.size(), space])
	lines.append("Controls: %d   Logic links: %d" % [Vehicle.controls_of(build).size(), design.links.size()])
	var drive := design.build.get_drive(design.settings)
	if DriveText.has_drive(drive):
		lines.append_array(DriveText.lines(drive))
	return lines


# ------------------------------------------------------------------ the clipboard

## From the select menu or the keys: &"copy", &"cut", &"paste", &"delete", &"clear", &"all", &"unlink"
## (the links in and out of the selection), &"material" (Set Material: _set_selection_material()).
func use_clipboard(action: StringName) -> void:
	if tool != Tool.SELECT:
		set_tool(Tool.SELECT)
	match action:
		&"copy", &"cut":
			if selection.is_empty():
				ui.say("Select parts first.")
				return
			if not selection.copy(design, action == &"cut" and _may_change()):
				ui.say("Nothing to copy here." if selection.parts_in(design).is_empty() else "Too many parts: at most %d at once." % BuildSelection.MOST)
				return
			ui.tools.set_can_paste(true)
			if action == &"cut" and _may_change():
				_delete_selection()
			ui.say("Cut %d parts." % selection.clipboard.size() if action == &"cut" else "Copied %d parts." % selection.clipboard.size())
		&"paste":
			if selection.clipboard.is_empty():
				ui.say("Nothing is copied yet.")
				return
			if _pasting:
				return
			_paste_was = [selection.low, selection.high]
			_pasting = true
			_float_paste(_first_paste_at())
			ui.say("Drag the copy over the vehicle or along its arrows, turn or mirror it with the keys; click outside it to place it.")
			refresh_tools()
		&"delete":
			if _may_change():
				_delete_selection()
		&"clear":
			selection.clear()
		&"unlink":
			if selection.is_empty():
				ui.say("Select parts first.")
			elif _may_change_extras():
				var count := _unlink_outside()
				ui.say("Cleared %d links to parts outside the selection." % count if count > 0 else "No links go in or out of the selection.")
		&"all":
			selection.choose_all(design)
		&"material":
			_set_selection_material()


## Set Material: the light alloy parts in the selection are made of the material chosen beside it;
## pressed again straight after (a double-click), every part in it is.
func _set_selection_material() -> void:
	if selection.is_empty():
		ui.say("Select parts first.")
		return
	if not _may_change():
		return
	var now := Time.get_ticks_msec()
	var every := now - _material_pressed < MATERIAL_TWICE_MS
	_material_pressed = -MATERIAL_TWICE_MS if every else now   # a third press is a first again
	var material := ui.tools.selection_made_of
	var parts: Array[Dictionary] = []
	for one in selection.parts_in(design):
		var was := int(one.get("material", 0))
		if was != material and (every or was == 0):
			parts.append(one)
	set_materials(parts, material)
	var named: String = PartCatalog.MATERIALS[material][0]
	if every:
		ui.say("Every part in the selection is now %s (%d changed)." % [named, parts.size()])
	elif parts.is_empty():
		ui.say("No light alloy parts in the selection to change. Double-click Set Material to change every part.")
	else:
		ui.say("%d light alloy %s now %s. Double-click Set Material to change every part." % [parts.size(), "part is" if parts.size() == 1 else "parts are", named])


## Takes away every link between a part in the selection and one outside it; links among the parts
## in it stay. How many went.
func _unlink_outside() -> int:
	var inside := {}
	for one in selection.parts_in(design):
		inside[LogicKeys.key_of(one.key)] = true
	var crossing: Array[String] = []
	for input: String in design.links:
		if inside.has(LogicKeys.part(input)) != inside.has(LogicKeys.part(design.links[input])):
			crossing.append(input)
	for input in crossing:
		design.apply_extra(["link", input, ""])
	return crossing.size()


func _delete_selection() -> void:
	var parts := selection.parts_in(design)
	if parts.is_empty():
		return
	design.edit(func(build: UnpBuild) -> void:
		for one in parts:
			build.remove(one.at, one.turn))


## Where the clipboard goes for what is under the mouse: its low corner, so it sits on the face.
func _paste_at(aim: Dictionary) -> Vector3i:
	var at: Vector3i = aim.free
	var size := selection.clip_size
	var side: Vector3i = aim.side
	for axis in 3:
		if side[axis] < 0:
			at[axis] -= size[axis] - 1
		elif side[axis] == 0:
			at[axis] -= size[axis] / 2
	return at


## What pasting with the clipboard's low corner at `at` does: {copies: the parts of each copy (the
## pasted one and its mirror images) that go in, keys: for each copy, what the parts of the clipboard go by
## there ("x,y,z" -> "x,y,z", VehicleDesign.key_of()), gone: the parts of the vehicle in their way (deleted:
## what is pasted comes first), refused: parts that can't go there even so (outside the area)}.
func _paste_plan(at: Vector3i) -> Dictionary:
	var copies: Array = []
	var keys: Array[Dictionary] = []
	for one in selection.pasted_at(at):
		var images := mirrored(one)
		while copies.size() < images.size():
			copies.append([])
			keys.append({})
		for k in images.size():
			copies[k].append(images[k])
			keys[k][VehicleDesign.key_of(one.key)] = VehicleDesign.key_of(images[k].at + UnpBuild.get_shape_key(images[k].shape, images[k].turn, images[k].size, int(images[k].setup)))
	var gone := {}
	var refused: Array[Dictionary] = []
	var taken := {}
	var kept: Array = []
	var so_far: Array[Dictionary] = []
	for copy: Array in copies:
		var fits: Array[Dictionary] = []
		for one: Dictionary in copy:
			if taken.has(VehicleDesign.spot_of(one)):
				continue
			taken[VehicleDesign.spot_of(one)] = true
			if bool(UnpBuild.get_shape_info(int(one.shape)).frame):   # on glass that may come with it: tried after the rest
				fits.append(one)
				continue
			if not _has_room(so_far + ([one] as Array[Dictionary])):
				refused.append(one)
				continue
			so_far = _ends_of(so_far + ([one] as Array[Dictionary]))
			if not _why_not(one).is_empty():
				var way := design.build.get_in_the_way(one.at, one.shape, one.turn, one.size, int(one.setup))
				if way.is_empty():
					refused.append(one)
					continue
				for there: Dictionary in way:
					gone[VehicleDesign.spot_of(there)] = there
			fits.append(one)
		kept.append(fits)
	var parts: Array[Dictionary] = []
	parts.assign(gone.values())
	return {"copies": kept, "keys": keys, "gone": parts, "refused": refused}


## Where a new paste is first shown: on what is under the mouse, else on top of the vehicle.
func _first_paste_at() -> Vector3i:
	if not _aim.is_empty():
		return _paste_at(_aim)
	if design.build.get_count() == 0:
		return -selection.clip_size / 2 * Vector3i(1, 0, 1)
	var low := design.build.get_low()
	return Vector3i(low.x, design.build.get_high().y + 1, low.z)


## The clipboard shown with its low corner at `at`, in the selection box (with only its arrows).
func _float_paste(at: Vector3i) -> void:
	_paste_low = at
	selection.low = at
	selection.high = at + selection.clip_size


## Whether a point of the screen is on the box of what is being pasted.
func _on_paste(point: Vector2) -> bool:
	var ray := _ray(point)
	var box := AABB(Vector3(selection.low) * VehicleDesign.GRID, Vector3(selection.high - selection.low) * VehicleDesign.GRID).grow(0.01)
	return box.intersects_ray(ray[0], ray[1]) != null


## Stops pasting; `place`: puts it where it is shown first, else the selection is as it was.
func _end_paste(place: bool) -> void:
	if not _pasting:
		return
	_pasting = false
	if place:
		_paste_into(_paste_low)
		selection.low = _paste_low
		selection.high = _paste_low + selection.clip_size
	else:
		selection.low = _paste_was[0]
		selection.high = _paste_was[1]
	refresh_tools()


## Pastes with the low corner where it goes for what is under the mouse.
func _paste(aim: Dictionary) -> void:
	if not aim.is_empty():
		_paste_into(_paste_at(aim))


func _paste_into(at: Vector3i) -> void:
	if not _may_change():
		return
	var plan := _paste_plan(at)
	# Each copy is of new bodies of its own, joined to nothing.
	var placed: Array[Dictionary] = []
	var refused: int = (plan.refused as Array).size()
	for copy: Array in plan.copies:
		var renamed := {}
		for one: Dictionary in copy:
			for which: String in ["body", "head"]:
				var was := int(one.get(which, 0))
				if which == "head" and was == 0:
					continue
				if not renamed.has(was):
					renamed[was] = design.build.new_body()
				one[which] = renamed[was]
			placed.append(one)
	# Frames after the rest: they go only on glass, which may be in the paste.
	var is_frame := func(one: Dictionary) -> bool: return bool(UnpBuild.get_shape_info(int(one.shape)).frame)
	var rest: Array = placed.filter(func(one: Dictionary) -> bool: return not is_frame.call(one))
	placed.assign(rest + placed.filter(is_frame))
	if placed.is_empty():
		ui.say("There is no room for this here.")
		return
	var gone: Array = plan.gone
	design.edit(func(build: UnpBuild) -> void:
		for one: Dictionary in gone:   # what is pasted takes the place of what is in its way
			build.remove(one.at, one.turn)
		for one in placed:
			if not build.place(one.at, one.shape, one.turn, int(one.body), int(one.get("head", 0)), 0xFFFFFF, one.size, int(one.setup)):
				refused += 1
			else:
				var paints: PackedInt32Array = one.paint
				for i in paints.size():
					build.set_paint(one.at, i, paints[i], one.turn)
				if int(one.flags) != 0:
					build.set_flags(one.at, int(one.flags), one.turn)
				build.set_material(one.at, int(one.get("material", 0)), one.turn))
	var links := {}
	var set_there := {}
	for its_keys: Dictionary in plan.keys:   # options and links come along, to every copy (on a mirror, a part is in two: as in the first)
		for key: String in selection.clip_settings:
			var there: String = its_keys.get(key, "")
			var id := design.id_at(VehicleDesign.cell_of(there)) if not there.is_empty() else &""
			if id.is_empty() or set_there.has(there):
				continue
			set_there[there] = true
			for setting: StringName in selection.clip_settings[key]:
				design.set_setting(VehicleDesign.cell_of(there), setting, selection.clip_settings[key][setting])
		for key: String in selection.clip_links:
			var from: String = selection.clip_links[key]
			var input: String = its_keys.get(LogicKeys.part(key), "") + LogicKeys.suffix(key)
			if not links.has(input):
				links[input] = its_keys.get(LogicKeys.part(from), "") + LogicKeys.suffix(from)
	for key: String in selection.links_in:   # what was cut takes and gives as before, once
		links[LogicKeys.moved(key, at)] = selection.links_in[key]
	for key: String in selection.links_out:
		links[key] = LogicKeys.moved(selection.links_out[key], at)
	selection.links_in = {}
	selection.links_out = {}
	var keys := links.keys()
	keys.sort_custom(func(a: String, b: String) -> bool: return LogicKeys.slot(a) < LogicKeys.slot(b))   # a processor's inputs in order
	for key: String in keys:
		design.apply_extra(["link", key, links[key]])
	if refused > 0:
		ui.say("%d parts had no room and were left out." % refused)
	elif not gone.is_empty():
		ui.say("Pasted; %d parts in the way were deleted. Use Merge on the Bodies tool to join it to the vehicle." % gone.size())
	else:
		ui.say("Pasted as separate bodies. Use Merge on the Bodies tool to join them to the vehicle.")


# ------------------------------------------------------------------ into the world

## Makes the vehicle in the world where it stands at the vehicle editor, and leaves the editor.
func spawn() -> void:
	if _is_busy() or _vehicles == null or not _area_frame.is_valid() or not _may_change():
		return
	if design.build.get_count() == 0:
		ui.say("There is nothing to spawn yet.")
		return
	if not design.is_in_area():
		ui.say(TOO_LARGE)
		return
	_spawning = true
	_stop_moving()
	ui.close_panels()
	var bytes := design.build.to_bytes()
	var area := _area_frame
	var cell := Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID
	var spawning := func() -> String:
		return await _vehicles.spawn(design.name, bytes,
			func() -> Transform3D: return area.call() * Transform3D(Basis(), cell),
			func() -> Dictionary: return EditorStations.stand_at(area.call()), design.extras().merged({"editor": station}))
	if _vehicles.is_baked(bytes, design.extras().settings):   # spawned before as it is: no waiting, no loading screen
		var said: String = await spawning.call()
		_spawning = false
		if said.is_empty():
			close()
		else:
			ui.say(said)
		return
	var over := CanvasLayer.new()   # not in the editor, which closes before the screen goes
	over.layer = layer + 1
	get_parent().add_child(over)
	var screen := LoadingScreen.new()
	screen.plan("vehicle", [[&"vehicle", "Building the vehicle", 0.3]])
	over.add_child(screen)
	await screen.fade(1.0)
	screen.begin(&"vehicle")
	var problem: String = await spawning.call()
	screen.end(&"vehicle")
	_spawning = false
	if problem.is_empty():
		await screen.complete()
		close()
	else:
		ui.say(problem)
	await screen.fade(0.0)
	over.queue_free()


# ------------------------------------------------------------------ new, save, load

## A vehicle from the world back in the editor. Asks first about changes that aren't saved; `then`
## runs once it is in (and the one in the world may go). `own`: made by this player, so it is the
## saved vehicle of that name, if there is one.
func take_back(title: String, parts: PackedByteArray, extras: Dictionary, own: bool, then: Callable) -> void:
	if not visible or is_visiting() or _is_busy():
		return
	if _is_same_vehicle(parts, extras):   # what is in the editor already: nothing to lose
		ui.say("“%s” is back at the workbench" % title if not title.is_empty() else "The vehicle is back at the workbench")
		then.call()
		return
	# Cancel leaves the vehicle in the world and closes the editor again, as if R had not been pressed.
	_leave_vehicle("Bring the vehicle back?", func() -> void:
		var file := VehicleLibrary.find(title) if own else ""
		if not design.take_vehicle(title, file, Vector3i.ZERO, parts, Vehicles._clean_settings(extras.get("settings")), Vehicles._clean_links(extras.get("links"))):
			ui.say("This vehicle can't be read.")
			return
		var saved := VehicleDesign.new()   # the same as its file?
		design.unsaved = file.is_empty() or not VehicleLibrary.load_into(saved, file) \
			or saved.build.get_fingerprint() != design.build.get_fingerprint() or saved.extras() != design.extras()
		VehicleLibrary.keep_current()
		_refresh()
		ui.say("“%s” is back at the workbench" % title if not title.is_empty() else "The vehicle is back at the workbench")
		then.call(), close)


## The same parts, options and links as the vehicle in the editor.
func _is_same_vehicle(parts: PackedByteArray, extras: Dictionary) -> bool:
	var other := UnpBuild.new()
	if not other.take_bytes(parts) or other.get_fingerprint() != design.build.get_fingerprint():
		return false
	var mine := design.extras()
	return Vehicles._clean_settings(extras.get("settings")) == mine.settings and Vehicles._clean_links(extras.get("links")) == mine.links


func ask_new() -> void:
	if is_visiting() or _is_busy():
		return
	_leave_vehicle("Start a new vehicle?", func() -> void: design.reset())


## Does it at once, or asks first what to do with changes that aren't saved. `cancelled` runs when
## the question is closed without an answer.
func _leave_vehicle(title: String, action: Callable, cancelled := Callable()) -> void:
	if not design.unsaved:
		action.call()
		return
	var answered := [false]
	_dialog = UiDialog.ask(ui, title, "%s has changes that aren't saved." % _called(),
		{"Save First": func() -> void:
			answered[0] = true
			save(action),
		"Don't Save": func() -> void:
			answered[0] = true
			action.call()})
	if cancelled.is_valid():
		var check := func() -> void:   # after the button's own action, which runs once it has closed
			if not answered[0]:
				cancelled.call()
		_dialog.closed.connect(func() -> void: check.call_deferred())


## Saves over its own file, or the saved vehicle of the same name; one without either opens the Save
## As screen. `then` runs once it is saved.
func save(then := Callable()) -> void:
	if is_visiting():
		save_as()
	elif not design.file.is_empty():
		_write(then)
	elif not design.name.is_empty() and not VehicleLibrary.find(design.name).is_empty():
		design.file = VehicleLibrary.find(design.name)
		_write(then)
	else:
		_open_save_as(then)


## Goes on with a copy under another name; the file so far stays as it was last saved.
func save_as() -> void:
	if is_visiting():
		if _may_change():
			_save_copy()
		return
	_open_save_as(Callable())


## The Save As screen (VehiclePicker): over a saved vehicle (which is kept as a backup of it) or
## under a new name.
func _open_save_as(then: Callable) -> void:
	if _is_busy():
		return
	var picker := VehiclePicker.new()
	picker.saving = true
	picker.current_name = design.name
	picker.save_chosen.connect(func(title: String, file: String) -> void:
		if not file.is_empty() and file != design.file:
			VehicleLibrary.back_up(file)
		design.name = title
		design.file = file
		_write(then))
	_dialog = picker
	ui.add_child(picker)


## A copy of somebody else's vehicle among the own ones.
func _save_copy() -> void:
	_dialog = UiDialog.ask_text(ui, "Save a Copy", "What is it called?", design.name, "Save", func(entered: String) -> String:
		var chosen := Storage.clean_name(entered)
		if chosen.is_empty():
			return "Enter a name."
		if not VehicleLibrary.find(chosen).is_empty():
			return "Another vehicle already has this name."
		var copy := VehicleDesign.new()
		copy.name = chosen
		if not copy.take_parts(design.build.to_bytes()) or VehicleLibrary.save(copy) != OK:
			return "Saving failed."
		_take_thumbnail(copy)
		ui.say("Saved among your own vehicles")
		return "")


func _write(then: Callable) -> void:
	_back_up(design.file)
	var err := VehicleLibrary.save(design)
	if err != OK:
		ui.say("Saving failed (%s)" % error_string(err))
		return
	VehicleLibrary.keep_current()
	_take_thumbnail()
	_refresh()
	ui.say("Saved")
	if then.is_valid():
		then.call()


## A picture of the vehicle, for the file of `of` (or its own).
func _take_thumbnail(of: VehicleDesign = null) -> void:
	var which := of if of else design
	if which == null or which.file.is_empty() or which.build.get_count() == 0:
		return
	var meshes: Array[Mesh] = []
	for chunk: Vector3i in which.build.get_chunks():
		var arrays := which.build.get_chunk_mesh(chunk)
		if not arrays.is_empty():
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			meshes.append(mesh)
	var path := VehicleLibrary.thumbnail_path(which.file)
	var image := await EditorStage.take_picture(get_parent(), meshes, which.bounds())
	if image and DirAccess.make_dir_recursive_absolute(path.get_base_dir()) == OK:
		image.save_webp(path, true, 0.85)


func ask_load() -> void:
	if is_visiting() or _is_busy():
		return
	var picker := VehiclePicker.new()
	picker.chosen.connect(func(file: String) -> void:
		_leave_vehicle("Load another vehicle?", func() -> void:
			if not VehicleLibrary.load_into(design, file):
				ui.say("This vehicle can't be read.")))
	picker.backup_chosen.connect(func(file: String, backup: String) -> void:
		_leave_vehicle("Load another vehicle?", func() -> void:
			if VehicleLibrary.load_backup(design, file, backup):
				_take_thumbnail()
				ui.say("The backup is back. How it was before is a backup now.")
			else:
				ui.say("This backup can't be read.")))
	picker.deleted.connect(func(file: String) -> void:
		if design.file == file:   # what is in the editor stays, as a vehicle that was never saved
			design.file = ""
			design.name = ""
			design.unsaved = true
			_refresh())
	_dialog = picker
	ui.add_child(picker)


# ------------------------------------------------------------------ controls

## Keys that menus would take for themselves otherwise (Tab), the end of a drag over a menu, which
## would otherwise keep the mouse button for itself, and the view turning on while the mouse goes
## over a menu (the inventory, a panel) with the button held.
func _input(event: InputEvent) -> void:
	if ui == null:   # never opened yet: in the world, keys like Ctrl (fly much faster) come by too
		return
	if _lets_go_of_ctrl(event) and ui.logic_view.is_holding():   # a link is held only while Ctrl is
		ui.logic_view.cancel()
		ui.logic_view.queue_redraw()
		if _press.has("logic"):
			_press = {}
	if event is InputEventKey and _takes_input() and InputActions.triggered(event, &"editor_inventory"):
		show_inventory(not ui.inventory.visible)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and not view.gesture.is_empty() and _takes_input():
		view.take_motion((event as InputEventMouseMotion).screen_relative, get_window().size.y)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and not view.gesture.is_empty() and (event.is_action_released(&"editor_look") \
			or event.is_action_released(&"editor_orbit") or event.is_action_released(&"editor_pan")):
		view.end(get_viewport())   # (let go over a menu too)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and not _press.is_empty() and _takes_input() \
			and (event.is_action_released(&"editor_place") or event.is_action_released(&"editor_pick_color")):
		_release()
		get_viewport().set_input_as_handled()


static func _lets_go_of_ctrl(event: InputEvent) -> bool:
	return event is InputEventKey and not event.pressed and (event as InputEventKey).keycode == KEY_CTRL


func _takes_input() -> bool:
	return visible and Game.state == Game.State.IN_GAME and not Game.is_transitioning() and not _is_busy()


## Everything pressed while the editor is open is for the editor, apart from the performance numbers.
func _unhandled_input(event: InputEvent) -> void:
	if not visible or Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	for always: StringName in [&"toggle_performance", &"toggle_performance_graphs"]:
		if InputActions.triggered(event, always):
			return
	if not _is_busy():
		_take(event)
	if not event is InputEventMouseMotion or not view.gesture.is_empty():
		get_viewport().set_input_as_handled()


func _take(event: InputEvent) -> void:
	# A click on the view closes the inventory and the panels at the top: the left button does just
	# that, the right one turns the view as well.
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed and ui.any_panel_open() \
			and (event as InputEventMouseButton).button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		show_inventory(false)
		ui.close_panels()
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			return
	if event is InputEventMouseMotion:
		view.take_motion(event.screen_relative, get_window().size.y)
	elif event.is_action_released(&"editor_look") or event.is_action_released(&"editor_orbit") or event.is_action_released(&"editor_pan"):
		view.end(get_viewport())
	elif event.is_action_released(&"editor_place") or event.is_action_released(&"editor_pick_color"):
		_release()
	elif InputActions.is_escape(event):
		_go_back()
	elif _take_camera(event) or _take_tool(event) or _take_part(event):
		pass
	elif InputActions.triggered(event, &"undo", true):
		undo()
	elif InputActions.triggered(event, &"redo", true):
		redo()
	elif InputActions.triggered(event, &"quick_save") or InputActions.triggered(event, &"editor_save"):
		save()
	elif InputActions.triggered(event, &"editor_spawn"):
		spawn()
	elif InputActions.triggered(event, &"toggle_controls_hint"):
		ui.hints.toggle()
	elif InputActions.triggered(event, &"editor_chat"):
		ui.chat.start_typing()


func _take_camera(event: InputEvent) -> bool:
	for entry: Array in [[&"editor_pan", "pan"], [&"editor_orbit", "orbit"], [&"editor_look", "look"]]:
		if InputActions.triggered(event, entry[0]):
			# A drag goes on while the view turns: its far end follows the mouse where it was.
			_held_mouse = _mouse() if not _press.is_empty() else Vector2(-1, -1)
			view.begin(EditorCamera.gesture_for(entry[1]), get_viewport())
			return true
	# The wheel over a menu (the part inventory at the end of its list, say) is never for the view.
	var over_ui := get_viewport().gui_get_hovered_control() != null
	if InputActions.triggered(event, &"editor_zoom_in"):
		if not over_ui:
			view.dash(1.0)
	elif InputActions.triggered(event, &"editor_zoom_out"):
		if not over_ui:
			view.dash(-1.0)
	elif InputActions.triggered(event, &"editor_centre"):
		view.show_all()
	else:
		return false
	return true


func _take_tool(event: InputEvent) -> bool:
	if InputActions.triggered(event, &"editor_pick_color"):   # Ctrl + click
		_aim = _find_aim(_mouse())
		if tool == Tool.SELECT and not _pasting:
			if not _aim.is_empty() and not _aim.get("floor", false):
				selection.choose(_part_at(_aim))
		elif tool == Tool.PAINT:
			pick_color()
		elif tool == Tool.MATERIAL:
			pick_material()
		elif tool == Tool.LOGIC and ui.logic_view.hold(_mouse()):
			if ui.logic_view.is_holding() and not _may_change_extras():
				ui.logic_view.cancel()
			elif ui.logic_view.is_holding():
				_press = {"logic": true}   # (let go on another ring: linked there too)
		else:   # the part and the colour of the face under the mouse
			pick_color()
			pick_part()
		return true
	if InputActions.triggered(event, &"editor_place"):
		_on_press(event)
		return true
	for which: int in KEYS:
		if InputActions.triggered(event, KEYS[which]):
			toggle_tool(which)
			return true
	for entry: Array in [[&"editor_copy", &"copy"], [&"editor_cut", &"cut"], [&"editor_paste", &"paste"], [&"editor_clear_selection", &"delete"]]:
		if InputActions.triggered(event, entry[0]):
			use_clipboard(entry[1])
			return true
	return false


func _take_part(event: InputEvent) -> bool:
	for axis in 3:
		if InputActions.triggered(event, [&"editor_rotate_x", &"editor_rotate_y", &"editor_rotate_z"][axis]):
			turn_part(axis, (event as InputEventWithModifiers).shift_pressed)
			return true
		if InputActions.triggered(event, [&"editor_flip_x", &"editor_flip_y", &"editor_flip_z"][axis]):
			flip_part(axis)
			return true
	for i in SLOTS:
		if InputActions.triggered(event, StringName("editor_slot_%d" % (i + 1))):
			choose_slot(i)
			return true
	for way: int in [1, -1]:
		if InputActions.triggered(event, &"editor_next_size" if way > 0 else &"editor_previous_size"):
			step_size(way)
			return true
	return false


## The next (or previous, `way` -1) size or kind of the part being placed, from the end round to the
## start: wedge 1x1, 1x2, 1x4, 1x8. It goes in the hotbar slot the part is in, if it is in one.
func step_size(way: int) -> void:
	var sizes := PartCatalog.variants_of(part)
	var at := sizes.find(PartCatalog.catalog_id(part))
	if sizes.size() < 2 or at < 0:
		return
	var next := sizes[posmod(at + way, sizes.size())]
	for i in SLOTS:
		if ui.slot_part(i) == part:
			put_in_slot(i, next)
			break
	choose_part(next)
	ui.show_readout(next)


## What Esc closes first.
func _go_back() -> void:
	if ui.inventory.visible:
		show_inventory(false)
	elif ui.settings_panel.visible or ui.people.visible:
		ui.close_panels()
	elif not _press.is_empty() or ui.logic_view.is_holding():
		_press = {}
		ui.logic_view.cancel()
	elif _pasting or not _merging.is_empty():
		_end_paste(false)
		_merging = {}
		refresh_tools()
	elif not _stretching.is_empty():
		_choose_stretched({})
	elif ui.part_panel.visible:
		_set_tuned(null)
		ui.part_panel.close()
	elif tool != Tool.PLACE:
		paint_menu = paint_menu and tool != Tool.PAINT
		set_tool(Tool.PLACE)
	elif mirror_menu or paint_menu:
		mirror_menu = false
		_close_colors()
	else:
		ask_close()


func show_inventory(on: bool) -> void:
	view.end(get_viewport())
	ui.close_panels()
	ui.inventory.visible = on
	if on:
		ui.inventory.search.grab_focus()
		ui.inventory.search.select_all()
	else:
		UI.clear_focus()


func _mouse() -> Vector2:
	if _held_mouse.x >= 0.0 and not view.gesture.is_empty():
		return _held_mouse
	_held_mouse = Vector2(-1, -1)
	return get_viewport().get_mouse_position()


## The mouse went down on the stage. What it is on is kept in `_press` until it comes up.
func _on_press(event: InputEvent) -> void:
	# Where it was clicked; with a key, where the mouse is.
	var point: Vector2 = (event as InputEventMouse).position if event is InputEventMouse else _mouse()
	var modifiers := event as InputEventWithModifiers
	UI.clear_focus()
	_aim = _find_aim(point)
	var plane := ui.tools.moving_plane if mirror_menu and tool != Tool.MOVE else -1
	if plane >= 0 and _arrow_under(point, _plane_point(plane), plane) >= 0:
		_press = {"plane": plane, "start": _along(point, _plane_point(plane), plane), "at": ui.tools.mirror_at[plane]}
		return
	match tool:
		Tool.PLACE:
			if is_manifold(part):   # a whole bank at once, without dragging
				if _may_change():
					place_on(_aim)
			elif not _aim.is_empty() and _may_change():
				_press = {"target": target_for(_aim), "point": _aim.point, "mouse": point}
		Tool.DELETE, Tool.MATERIAL:
			if not _aim.is_empty() and not _aim.get("floor", false) and _may_change():
				_press = {"from": _part_at(_aim), "material": tool == Tool.MATERIAL}
				_press.to = _press.from
		Tool.PAINT:
			if _may_change():
				paint_at(_aim)
		Tool.LOGIC:
			if ui.logic_view.press(point, modifiers != null and modifiers.shift_pressed):
				if ui.logic_view.is_dragging() and not _may_change_extras():
					ui.logic_view.cancel()
				else:
					_press = {"logic": true}
		Tool.TUNE:
			var wanted := _tunable_at(_aim)
			if not wanted.is_empty():
				var at: Vector3i = wanted.key
				_set_tuned(at)
				if event is InputEventMouseButton and (event as InputEventMouseButton).double_click and LogicKeys.is_processor(design.id_at(at)):
					open_processor(at)
				elif event is InputEventMouseButton and (event as InputEventMouseButton).double_click and LogicPorts.is_engine(design.id_at(at)):
					open_engine(at)
		Tool.BODIES:
			_press_body()
		Tool.SELECT:
			_press_select(point, modifiers)
		Tool.MOVE:
			var arrow := _arrow_under(point, _arrows_at())
			if arrow >= 0:
				_press = {"arrow": arrow, "start": _along(point, _arrows_at(), arrow), "shift": design.shift}
		Tool.STRETCH:
			_press_stretch(point)
		Tool.VOLUMES:
			_choose_volume(_volume_under)


func _press_body() -> void:
	if _aim.is_empty() or _aim.get("floor", false):
		if not _merging.is_empty():
			_merging = {}
			ui.part_panel.close()
		return
	var id := _body_of(_aim)
	var number := 0
	for body: Dictionary in _bodies_now():
		if int(body.id) == id:
			if not _merging.is_empty() and int(_merging.id) == id:   # the chosen one again: let go
				_merging = {}
				ui.part_panel.close()
			elif not _merging.is_empty() and not design.locked and _may_change() and _merge_into(body):
				pass
			else:
				_merging = body
				ui.part_panel.show_body(body, number, MAIN_BODY if number == 0 else body_color(number - 1), design.locked)
			return
		number += 1


## The body of what the mouse is on: the moving side of a joint for its head.
func _body_of(aim: Dictionary) -> int:
	var one := _part_at(aim)
	return int(one.get("head", 0)) if aim.moving else int(one.get("body", 0))


func _press_select(point: Vector2, modifiers: InputEventWithModifiers) -> void:
	if _pasting:   # its arrows move it, dragged it goes over the vehicle; a click away places it
		var arrow := _handle_under(point)
		if arrow >= BuildSelection.ARROWS:
			_press = {"handle": arrow, "low": selection.low, "high": selection.high, "mouse": point}
		elif _on_paste(point):
			_press = {"float": true, "mouse": point}
		else:
			_end_paste(true)
		return
	var handle := _handle_under(point)
	if handle >= 0:
		_press = {"handle": handle, "low": selection.low, "high": selection.high, "mouse": point}
		return
	if _aim.is_empty() or _aim.get("floor", false):
		selection.clear()
		return
	var one := _part_at(_aim)
	if modifiers and modifiers.shift_pressed:
		selection.take_in(one)
	else:
		_press = {"from": one, "to": one, "select": true}


func _release() -> void:
	var point := _mouse()
	if _press.has("target"):
		var found := _placeable(_dragged(point))
		var left_out: int = found.left_out
		if not found.parts.is_empty():
			_place_parts(found.parts)
			if left_out > 0:
				ui.say("%d %s had no room and %s left out." % [left_out, "part" if left_out == 1 else "parts", "was" if left_out == 1 else "were"])
		elif left_out > 0:
			ui.say(found.why)
	elif _press.has("select"):
		var box := _box_of(_press.from, _press.to)
		selection.low = box[0]
		selection.high = box[1]
	elif _press.has("from") and _press.get("material", false):
		set_materials(parts_between(_press.from, _press.to, true), ui.tools.made_of)
	elif _press.has("from"):
		delete_parts(_with_manifolds(parts_between(_press.from, _press.to)))
	elif _press.has("logic"):
		ui.logic_view.release(point, Input.is_key_pressed(KEY_CTRL))
	elif _press.has("stretch"):
		_stretch_to(_press.to_at, _press.to_size)
	_press = {}
	ui.show_size(design)


## The parts the drag that began with `_press` makes now (EditorDrag).
func _dragged(point: Vector2) -> Array[Dictionary]:
	var ray := _ray(point)
	# The sheet goes the way the camera looks now, and the drag is measured from where the first part
	# is seen now: turning the view while holding the button goes on dragging.
	var looking := _ray(get_viewport().get_visible_rect().size * 0.5)[1]
	# Over a part: to the cell the part would go to there, wherever the camera looks.
	var end: Variant = null
	if not _aim.is_empty() and not _aim.get("floor", false):
		var there := target_for(_aim)
		if int(there.turn) == int(_press.target.turn):
			end = there.at
	return EditorDrag.parts(_press.target, _sheet_facing(looking), _press.point, ray, _to_screen, point, _to_screen(_press.point),
		Input.is_key_pressed(KEY_SHIFT), end)


## The flat sheet a drag spreads over, as the camera looks: level looking down or
## up, upright and facing the camera looking ahead. Its normal, a cell step toward the camera.
static func _sheet_facing(way: Vector3) -> Vector3i:
	var axis := 0
	for i in 3:
		if absf(way[i]) > absf(way[axis]):
			axis = i
	var normal := Vector3i.ZERO
	normal[axis] = -1 if way[axis] > 0.0 else 1
	return normal


# ------------------------------------------------------------------ arrows: moving the vehicle, mirror planes

func _arrows_at() -> Vector3:
	return design.bounds().get_center()


## Where the arrow of a mirror plane is: on the plane, in the middle of the vehicle.
func _plane_point(axis: int) -> Vector3:
	var at := design.bounds().get_center()
	at[axis] = ui.tools.mirror_at[axis] * 0.5 * VehicleDesign.GRID
	return at


## Which arrow (at `at`) is under a point of the screen: 0..2, or -1. `only`: just that one.
func _arrow_under(point: Vector2, at: Vector3, only := -1) -> int:
	var length := stage.arrow_length(at)
	var best := -1
	var nearest := 22.0
	for axis in 3:
		if only >= 0 and axis != only:
			continue
		var tip := Vector3.ZERO
		tip[axis] = length
		var on_line := Geometry2D.get_closest_point_to_segment(point, _to_screen(at + tip * 0.15), _to_screen(at + tip))
		if on_line.distance_to(point) < nearest:
			nearest = on_line.distance_to(point)
			best = axis
	return best


## How far along a line (through `at`, along `axis`) the mouse is, in the area (metres).
func _along(point: Vector2, at: Vector3, axis: int) -> float:
	var ray := _ray(point)
	var line := at + _place
	var way := Vector3.ZERO
	way[axis] = 1.0
	var points := Geometry3D.get_closest_points_between_segments(line - way * 400.0, line + way * 400.0, ray[0] + _place, ray[0] + _place + ray[1] * 800.0)
	return points[0][axis]


func _drag_arrow(point: Vector2) -> void:
	var axis: int = _press.arrow
	var wanted: Vector3i = _press.shift
	wanted[axis] += roundi((_along(point, _arrows_at(), axis) - _press.start) / VehicleDesign.GRID)
	if wanted != design.shift:
		design.move_by(wanted - design.shift)
		_after_moving()


func _drag_plane(point: Vector2) -> void:
	var axis: int = _press.plane
	var cells := roundi((_along(point, _plane_point(axis), axis) - _press.start) / VehicleDesign.GRID)
	var wanted: int = _press.at + cells * 2
	# Within the area, and half a block past its edge at most.
	var place := design.place_in_area(is_centred())
	var low: int = design.area_low()[axis] - place[axis]
	var high: int = design.area_high()[axis] - place[axis]
	wanted = clampi(wanted, low * 2 - 1, high * 2 + 1)
	if wanted != ui.tools.mirror_at[axis]:
		ui.tools.mirror_at[axis] = wanted
		ui.tools.show_mirror()
		_show_mirror()


func _after_moving() -> void:
	design.settle(is_centred())
	# The vehicle moves and the camera stays, so in the vehicle's frame the camera moves back.
	var now := Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID
	view.shift(_place - now)
	_place = now
	ui.tools.say_where(design.shift)
	_refresh()


func put_in_the_middle() -> void:
	design.fixed = design.middle()
	design.move_by(-design.shift)
	_after_moving()


## Which handle of the selection is under a point of the screen, or -1.
func _handle_under(point: Vector2) -> int:
	if selection.is_empty():
		return -1
	var first := BuildSelection.ARROWS if _pasting else 0   # (what is pasted has only its arrows)
	var box := AABB(Vector3(selection.low) * VehicleDesign.GRID, Vector3(selection.high - selection.low) * VehicleDesign.GRID)
	var best := -1
	var nearest := 18.0
	for i in range(first, BuildSelection.HANDLES.size()):
		var at := BuildSelection.handle_point(box, i)
		var distance := _to_screen(at).distance_to(point)
		if i >= BuildSelection.ARROWS:   # anywhere along the arrow but its very beginning
			var tip := at + Vector3(BuildSelection.HANDLES[i]) * stage.selection_arrow_length(at)
			distance = Geometry2D.get_closest_point_to_segment(point, _to_screen(at.lerp(tip, 0.25)), _to_screen(tip)).distance_to(point)
		if distance < nearest:
			nearest = distance
			best = i
	return best


func _drag_handle(point: Vector2) -> void:
	var handle: int = _press.handle
	var low: Vector3i = _press.low
	var high: Vector3i = _press.high
	var box := AABB(Vector3(low) * VehicleDesign.GRID, Vector3(high - low) * VehicleDesign.GRID)
	var from := BuildSelection.handle_point(box, handle)
	var cells := Vector3i.ZERO
	# A side along its axis, or with an arrow the whole box.
	var axis := handle - BuildSelection.ARROWS if handle >= BuildSelection.ARROWS else handle / 2
	cells[axis] = roundi((_along(point, from, axis) - _along(_press.mouse, from, axis)) / VehicleDesign.GRID)
	selection.moved(handle, low, high, cells)


# ------------------------------------------------------------------ every frame

func _stop_moving() -> void:
	view.end(get_viewport())
	_press = {}
	if ui:
		ui.logic_view.cancel()


func _process(delta: float) -> void:
	var playing := _takes_input()
	if not playing:
		_stop_moving()
	# Ctrl+S and the like don't move anything, nor does typing in a field.
	view.step(delta, playing and not Input.is_key_pressed(KEY_CTRL) and get_viewport().gui_get_focus_owner() == null)
	view.area_offset = _place
	if not _press.has("arrow"):
		_place = _place.lerp(Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID, 1.0 - exp(-delta * 10.0))
	if _parts_changed:
		_catch_up()
	_draw_changes()
	stage.camera.transform = view.get_transform()
	if sharing:
		sharing.camera = stage.camera.transform
		stage.show_others(sharing.looks, delta)
	stage.place(_place, _area_frame.call() if _area_frame.is_valid() else Transform3D.IDENTITY)
	var point := _mouse()
	var over_ui := get_viewport().gui_get_hovered_control() != null
	_aim = _find_aim(point) if playing and view.gesture.is_empty() and (not over_ui or not _press.is_empty()) else {}
	if _press.has("arrow"):
		_drag_arrow(point)
	elif _press.has("plane"):
		_drag_plane(point)
	elif _press.has("handle"):
		_drag_handle(point)
		if _pasting:
			_paste_low = selection.low
	elif _press.has("float"):
		if (_press.get("moving", false) or point.distance_to(_press.mouse) > 6.0) and not _aim.is_empty():
			_press.moving = true
			_float_paste(_paste_at(_aim))
	elif _press.has("stretch"):
		_drag_stretch(point)
	elif _press.has("from") and not _aim.is_empty() and not _aim.get("floor", false):
		_press.to = _part_at(_aim)
	if tool == Tool.LOGIC:
		ui.logic_view.step(point)
	_show_aim(point)
	_clash_wait -= delta
	if _clash_wait <= 0.0:
		_clash_wait = CLASH_EVERY
		stage.show_clashes(_clashing_parts())


## With the real world behind it: the parts that would be in the ground or in something else (a
## vehicle, a player) if it were spawned now. Not for very large vehicles, which would take too long.
func _clashing_parts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not stage.is_in_world() or _vehicles == null or not _area_frame.is_valid() or design.build.get_count() == 0 \
			or design.build.get_count() > CLASH_MOST:
		return out
	var physics := _vehicles.physics_world
	var frame: Transform3D = _area_frame.call() * Transform3D(Basis(), Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID)
	var bounds := design.bounds()
	var crowded := not physics.is_box_free(frame * Transform3D(Basis(), bounds.get_center()), bounds.size * 0.49)
	var ground := {}   # column (x, z) -> the height of the ground in the vehicle's frame, metres
	var grid := VehicleDesign.GRID
	for part: Dictionary in design.build.get_parts_in(design.build.get_low(), design.build.get_high()):
		var at: Vector3i = part.at
		var size := VehicleDesign.box_of(part)
		var low := Vector3(at) * grid
		var deep := false
		for x in size.x:
			for z in size.z:
				var column := Vector2i(at.x + x, at.z + z)
				if not ground.has(column):
					var middle := Vector3((column.x + 0.5) * grid, 0.0, (column.y + 0.5) * grid)
					ground[column] = -physics.get_height_above_ground(frame * middle)
				deep = deep or low.y < float(ground[column]) - 0.02
		if deep or (crowded and not physics.is_box_free(frame * Transform3D(Basis(), low + Vector3(size) * grid * 0.5), Vector3(size) * grid * 0.47)):
			out.append(part)
	return out


## From and way of what is under a point of the screen, in the vehicle's frame.
func _ray(point: Vector2) -> Array[Vector3]:
	var screen := get_viewport().get_visible_rect().size.max(Vector2.ONE)
	var pixel := point / screen * Vector2(stage.size)
	var into := stage.frame.global_transform.affine_inverse()
	return [into * stage.camera.project_ray_origin(pixel), into.basis * stage.camera.project_ray_normal(pixel)]


func _to_screen(at: Vector3) -> Vector2:
	return stage.camera.unproject_position(stage.frame.global_transform * at) / Vector2(stage.size) * get_viewport().get_visible_rect().size


## For the logic view: [pixels, in front of the camera, how large (0.55..1)].
func _seen_at(at: Vector3) -> Array:
	var point := stage.frame.global_transform * at
	var seen := not stage.camera.is_position_behind(point)
	var away := stage.camera.global_position.distance_to(point)
	return [_to_screen(at), seen, clampf(2.4 / maxf(away, 0.01), 0.55, 1.0)]


func _show_aim(point: Vector2) -> void:
	var marked: Array[Dictionary] = []
	var refused: Array[Dictionary] = []
	var color := Color.hex((ui.tools.color << 8) | 0xFF)
	var fill := GHOST_FILL
	var edges := true
	var box: Array[Vector3i] = [Vector3i.ZERO, Vector3i.ZERO]
	var box_color := EditorStage.DELETE
	var active_body := -1.0
	var face_lines := PackedVector3Array()
	match tool:
		Tool.PLACE:
			var parts: Array[Dictionary] = []
			if _press.has("target"):
				parts = _dragged(point)
			elif is_manifold(part):
				parts = manifolds_for(_aim)
			elif not _aim.is_empty():
				parts = [target_for(_aim)]
			if not parts.is_empty():
				var found := _placeable(parts)
				marked = found.parts
				refused = found.refused
				if _press.has("target") and parts.size() > 1:
					var span := _span(parts)
					ui.show_size(design, span[1] - span[0], marked.size())
				if _bodies_now().size() > 1:
					active_body = UnpBuild.get_body_key(int(parts[0].get("body", 0)))
		Tool.DELETE:
			color = EditorStage.DELETE
			fill = 0.45
			if _press.has("from"):
				marked = _with_manifolds(parts_between(_press.from, _press.to))
				if VehicleDesign.spot_of(_press.to) != VehicleDesign.spot_of(_press.from):
					box = _box_of(_press.from, _press.to)
					ui.show_size(design, box[1] - box[0], marked.size())
			elif not _aim.is_empty() and not _aim.get("floor", false):
				var one := _part_at(_aim)
				marked = _with_manifolds(parts_between(one, one))
		Tool.MATERIAL:
			color = PartCatalog.MATERIALS[ui.tools.made_of][2]
			fill = 0.45
			edges = true
			if _press.has("from"):
				marked = parts_between(_press.from, _press.to, true)
				if VehicleDesign.spot_of(_press.to) != VehicleDesign.spot_of(_press.from):
					box = _box_of(_press.from, _press.to)
					ui.show_size(design, box[1] - box[0], marked.size())
			elif not _aim.is_empty() and not _aim.get("floor", false):
				var one := _part_at(_aim)
				marked = parts_between(one, one, true)
		Tool.BODIES:   # the whole body under the mouse; the chosen one stands out, the others darker
			fill = 0.0
			color = Color.WHITE
			var hovered := -1
			if not _aim.is_empty() and not _aim.get("floor", false):
				hovered = _body_of(_aim)
				marked = _parts_of_body(hovered)
			var chosen := int(_merging.id) if not _merging.is_empty() else hovered
			if chosen >= 0 and _bodies_now().size() > 1:
				active_body = UnpBuild.get_body_key(chosen)
		Tool.PAINT:
			face_lines = _paint_outline()
			if _aim.get("decor", false):   # a control's knob, frame or lens: no face of it to outline
				marked = [_part_at(_aim)]
		Tool.TUNE:
			fill = 0.0
			var shown := design.build.get_keyed(_tuned) if _tuned != null else _tunable_at(_aim)
			if not shown.is_empty():
				marked.assign(design.engine_at(shown.key))   # all of an engine
				if marked.is_empty():
					marked = [shown]
				color = Color.WHITE
		Tool.STRETCH:
			fill = 0.0
			color = EditorStage.SELECTION
			_check_stretched()
			if _press.has("stretch"):
				var now := _stretching.duplicate()
				now.at = _press.to_at
				now.size = _press.to_size
				if _stretch_problem(now.at, now.size).is_empty():
					marked = [now]
				else:
					refused = [now]
				ui.show_size(design, now.size, -1)
			elif not _stretching.is_empty():
				marked = [_stretching]
				var side := _stretch_side(_stretch_aim(point))
				if side >= 0:
					face_lines = _side_lines(_stretching, side)
			elif not _aim.is_empty() and not _aim.get("floor", false):
				marked = [_part_at(_aim)]
		Tool.SELECT:
			if _pasting:   # what goes in, and in red what it deletes (or what can't go in)
				var plan := _paste_plan(_paste_low)
				for copy: Array in plan.copies:
					marked.append_array(copy)
				for one: Dictionary in plan.gone:
					refused.append(one.duplicate())
				refused.append_array(plan.refused)
				fill = 0.3
				color = EditorStage.SELECTION
			elif _press.has("select"):
				box = _box_of(_press.from, _press.to)
				box_color = EditorStage.SELECTION
				ui.show_size(design, box[1] - box[0], -1 if box[1] == box[0] else design.build.get_parts_in(box[0], box[1] - Vector3i.ONE).size())
			elif not _aim.is_empty() and not _aim.get("floor", false) and _handle_under(point) < 0:
				marked = [_part_at(_aim)]
				color = EditorStage.SELECTION
				fill = 0.0
	if tool == Tool.VOLUMES:
		_aim_volume(point)
	for one in refused:
		one.refused = true
	stage.show_parts(marked + refused, color, fill, edges)
	if tool == Tool.STRETCH:
		stage.show_face_lines(face_lines, Color.WHITE, "stretch|%s" % [face_lines], 0.014)
	else:
		stage.show_face_lines(face_lines, Color.hex((ui.tools.color << 8) | 0xFF), _paint_key)
	var ghosts: Array[Dictionary] = []
	if tool == Tool.PLACE:
		ghosts = marked
	_show_ghost_turns(ghosts)
	stage.show_box(box[0], box[1], box_color)
	var lit := -1
	if tool == Tool.SELECT:
		lit = _press.get("handle", _handle_under(point))
		if _pasting and lit < BuildSelection.ARROWS:
			lit = -1
		stage.show_selection(selection.low, selection.high, lit, _pasting)
	else:
		stage.show_selection(Vector3i.ZERO, Vector3i.ZERO)
	if tool == Tool.MOVE:
		stage.show_arrows(true, _arrows_at(), _press.get("arrow", _arrow_under(point, _arrows_at())))
	elif mirror_menu and ui.tools.moving_plane >= 0:
		var axis := ui.tools.moving_plane
		stage.show_arrows(true, _plane_point(axis), axis if _press.has("plane") or _arrow_under(point, _plane_point(axis), axis) >= 0 else -1, axis)
	else:
		stage.show_arrows(false)
	stage.set_active_body(active_body)


## The material tool: parts of every material but light alloy in its colour, and the middle of the
## weight. Worked out again only when the parts have changed.
func _show_materials() -> void:
	if tool != Tool.MATERIAL:
		if not _materials_key.is_empty():
			_materials_key = ""
			stage.show_materials([], null)
		return
	var build := design.build
	var key := str(build.get_fingerprint())
	if key == _materials_key:
		return
	_materials_key = key
	var groups := []
	var counts := []
	counts.resize(PartCatalog.MATERIALS.size())
	counts.fill(0)
	var of := {}
	if build.get_count() > 0:
		for part: Dictionary in build.get_parts_in(build.get_low(), build.get_high()):
			var material := int(part.get("material", 0))
			counts[material] += 1
			if material != 0:
				if not of.has(material):
					of[material] = []
				of[material].append(part)
	for material: int in of:
		groups.append([of[material], PartCatalog.MATERIALS[material][2]])
	var mass := build.get_mass()
	stage.show_materials(groups, mass.centre if build.get_count() > 0 else null)
	ui.tools.show_mass(float(mass.mass), counts)


## The volume tool: every closed space in a colour of its own, more strongly the more it is filled
## (VOLUME_ALPHA). Worked out again only when the parts or the kinds have changed.
func _show_volumes() -> void:
	if tool != Tool.VOLUMES:
		if not _volumes_key.is_empty():
			_volumes_key = ""
			stage.show_volumes([])
		return
	var build := design.build
	var kinds := design.volume_kinds()
	var key := "%d|%s" % [build.get_fingerprint(), kinds]
	if key == _volumes_key:
		return
	_volumes_key = key
	var spaces := build.get_volumes()
	var shown := []
	for i in mini(spaces.size(), MOST_VOLUMES):
		# A hidden space takes in its own walls, out to their outside.
		shown.append([build.get_volume_mesh(i, kinds[i] == 2), body_color(i), VOLUME_ALPHA[kinds[i]], build.get_volume_edges(i, kinds[i] == 2)])
	stage.show_volumes(shown)
	ui.tools.show_volumes(spaces.size(), build.is_too_large_for_volumes())
	_volume_under = -1
	ui.tools.show_volume_under({}, 0)
	# The space shown on the left, as it is now (gone if it was opened).
	var chosen := build.get_volume_at(_volume_chosen) if _volume_chosen != null else -1
	_choose_volume(chosen if chosen < MOST_VOLUMES else -1)


## The space clicked with the volume tool (-1: none) is shown on the left, its kind to choose there.
func _choose_volume(volume: int) -> void:
	if volume < 0:
		if _volume_chosen != null:
			_volume_chosen = null
			ui.part_panel.close()
		stage.light_volume(_volume_under)
		return
	var space: Dictionary = design.build.get_volumes()[volume]
	_volume_chosen = Vector3i(space.first)
	ui.part_panel.show_volume(space, volume + 1, body_color(volume), design.volume_kinds()[volume], not _may_change_extras())
	stage.light_volume(volume)


## The kind chosen for a space on the left (by its first cell).
func set_volume_kind_of(first: Vector3i, kind: int) -> void:
	var volume := design.build.get_volume_at(first)
	if volume >= 0 and _may_change_extras():
		design.set_volume_kind(volume, kind)


## The space under the mouse stands out, and the menu says what it is.
func _aim_volume(point: Vector2) -> void:
	var ray := _ray(point)
	var under := design.build.get_volume_along(ray[0], ray[1]) if design.build.get_count() > 0 else -1
	under = under if under < MOST_VOLUMES else -1
	if under == _volume_under:
		return
	_volume_under = under
	var chosen := design.build.get_volume_at(_volume_chosen) if _volume_chosen != null else -1
	stage.light_volume(under if under >= 0 else chosen)
	var kinds := design.volume_kinds()
	ui.tools.show_volume_under(design.build.get_volumes()[under] if under >= 0 else {}, kinds[under] if under >= 0 else 0)


## The outline of what the paint tool would paint now, as EditorStage.show_face_lines() takes it:
## one face, a whole flat side, all faces of a colour, all seen from outside, or all. Worked out
## again only when what is aimed at, the way of painting or the vehicle changes.
func _paint_outline() -> PackedVector3Array:
	if _aim.is_empty() or _aim.get("floor", false):
		_paint_key = ""
		return PackedVector3Array()
	var one := _part_at(_aim)
	var paints: PackedInt32Array = one.paint
	var scope := ui.tools.scope
	if _aim.get("decor", false) and scope == "plane":
		scope = ""   # a control's own colour: just that (_paint())
	var color: int = paints[_aim.paint] if _aim.paint >= 0 and _aim.paint < paints.size() else 0
	var key := "%s|%s|%d|%s|%d|%d|%s|%s" % [scope, VehicleDesign.spot_of(one), _aim.paint, _paint_way(_aim), color, design.build.get_fingerprint(), ui.tools.mirror, ui.tools.mirror_at]
	if key == _paint_key:
		return _paint_lines
	_paint_key = key
	var faces: Array = []
	match scope:
		"outside", "all":
			faces = design.build.get_paint_faces(scope, 0, MOST_OUTLINED)
		"same":
			faces = design.build.get_paint_faces("same", color, MOST_OUTLINED)
		"plane":
			for face: Array in design.build.get_plane_faces(one.at, _aim.paint, one.turn):
				faces.append_array(_mirrored_faces(face[0], face[1], face[2], _paint_way(_aim)))
		_:
			faces = _mirrored_faces(one.at, _aim.paint, one.turn, _paint_way(_aim))
	_paint_lines = design.build.get_face_lines(faces)
	return _paint_lines


## The cells some parts span: [low, high (the first one outside)].
static func _span(parts: Array[Dictionary]) -> Array[Vector3i]:
	var low := Vector3i.ONE * (1 << 30)
	var high := -low
	for one in parts:
		low = low.min(one.at)
		high = high.max(one.at + VehicleDesign.box_of(one))
	return [low, high]


# ------------------------------------------------------------------ what the interface shows

func _refresh() -> void:
	ui.show_design(design)
	_show_mirror()


func _show_mirror() -> void:
	var planes: Array = [null, null, null]
	for axis in 3:
		if ui.tools.mirror[axis]:
			planes[axis] = ui.tools.mirror_at[axis] * 0.5 * VehicleDesign.GRID
	stage.show_mirror(planes, design.bounds(), ui.tools.moving_plane if mirror_menu else -1)


## Knobs, switches and sliders at their value at spawn, buttons up, dials at 0 and dark, lights dark (as while
## nothing is linked to them).
func _show_controls() -> void:
	var controls: Array = []
	for control: Dictionary in Vehicle.controls_of(design.build):
		var at: Vector3i = control.at
		var setting := design.setting_of(at)
		var shown := {"kind": control.kind, "at": at, "turn": control.turn, "settings": design.settings.get(control.key, {}).duplicate(), "paint": control.paint}
		match control.kind:
			&"switch":
				var last := 2.0 if setting.call(&"three", false) == true else 1.0
				shown.shares = [clampf(roundf(float(setting.call(&"start", 0.0))), 0.0, last) / last]
			&"button":
				shown.shares = [0.0]
			&"knob", &"dial":
				shown.shares = [_share_at_spawn(setting, &"min", &"max", &"start") if control.kind == &"knob" else 0.0]
			&"slider":
				shown.shares = []
				for i in LogicPorts.slider_count(setting):
					shown.shares.append(_share_at_spawn(setting, LogicPorts.slider_setting(&"min", i), LogicPorts.slider_setting(&"max", i), LogicPorts.slider_setting(&"start", i)))
			&"light", &"indicator", &"bulb":
				pass
			_:          # a processor
				shown.pins = design.linked_inputs(at)
				shown.name = str(design.get_setting(at, &"name"))   # blank until it is named
		controls.append(shown)
	stage.show_controls(controls)
	var pistons: Array = []
	for body: Dictionary in design.build.get_bodies():
		var shape := int(body.get("shape", -1))
		if shape >= 0 and not UnpBuild.get_shape_rods(shape, 0).is_empty():
			pistons.append({"shape": shape, "at": body.joint, "turn": int(body.joint_turn), "paint": body.get("paint", PackedInt32Array())})
	stage.show_pistons(pistons)


## Where a knob or slider is at spawn: 0 at its lowest, 1 at its highest.
static func _share_at_spawn(setting: Callable, low_name: StringName, high_name: StringName, start_name: StringName) -> float:
	var low := float(setting.call(low_name, 0.0))
	var high := float(setting.call(high_name, 100.0))
	var value := clampf(float(setting.call(start_name, 0.0)), minf(low, high), maxf(low, high))
	return 0.5 if absf(high - low) < 0.000001 else (value - minf(low, high)) / absf(high - low)


## Which way servos, hinges and carriages move (Settings "editor", "placement_indicators").
func _show_turns() -> void:
	var joints: Array = []
	if _shows_turns():
		for body: Dictionary in _bodies_now():
			if StringName(body.kind) in [&"main", &"loose"]:
				continue
			var turn := int(design.build.get_part(body.joint).get("turn", 0))
			if StringName(body.kind) == &"carriage":
				joints.append(_slide_mark(body.hinge, body.axis, turn))
				continue
			joints.append(_turn_mark(body.hinge, body.axis, StringName(body.kind) == &"servo", float(body.low), float(body.high), bool(body.large), turn))
		for end: Array in design.build.get_couplings().slice(0, MOST_COUPLINGS):
			joints.append(_coupling_mark(end))
	stage.show_turns(joints)


func _shows_turns() -> bool:
	return bool(Settings.get_value("editor", "placement_indicators")) and tool != Tool.LOGIC


## The arrows of a joint (EditorStage.show_turns()), its line through `point` (metres) along `axis`.
## They stand 0.1 m out from the sides of the part. A hinge's begin over its head (the part's own up,
## `turn`), so they never lie along its leaves.
static func _turn_mark(point: Vector3, axis: Vector3, servo: bool, low: float, high: float, large: bool, turn: int) -> Dictionary:
	var way := axis.normalized()
	var up := way.cross(Vector3.UP if absf(way.y) < 0.9 else Vector3.RIGHT).normalized()
	if not servo:
		var head := UnpBuild.get_turn_basis(turn) * Vector3.UP
		head -= way * head.dot(way)
		if head.length() > 0.5:
			up = head.normalized()
	# The physics turns by radians the right-hand way; the angles count the other way round.
	return {"point": point, "axis": way, "up": up, "radius": (0.3 if large else 0.1) + 0.1,
		"low": -1e9 if servo else -rad_to_deg(high), "high": 1e9 if servo else -rad_to_deg(low)}


## The green circle where a shaft goes on an engine (UnpBuild.get_couplings()), just out from its end.
static func _coupling_mark(end: Array, by := Vector3.ZERO) -> Dictionary:
	return {"ring": true, "point": by + (end[0] as Vector3) + (end[1] as Vector3) * 0.025, "axis": end[1], "radius": end[2]}


## A carriage's arrows (EditorStage.show_turns()): along `axis` both ways, just over the top of its
## block, which stands on `point` (metres, where it meets its track) on the part's own up (`turn`).
static func _slide_mark(point: Vector3, axis: Vector3, turn: int) -> Dictionary:
	var up := UnpBuild.get_turn_basis(turn) * Vector3.UP
	return {"point": point + up * (VehicleDesign.GRID + 0.02), "axis": axis.normalized(), "radius": VehicleDesign.GRID * 0.9, "slides": true}


## The arrows of the servos and hinges about to be placed.
func _show_ghost_turns(parts: Array[Dictionary]) -> void:
	var joints: Array = []
	if _shows_turns():
		for one in parts.slice(0, 8):
			var info := UnpBuild.get_shape_info(one.shape)
			var line := UnpBuild.get_joint_line(one.shape, one.turn)
			if int(info.get("ladder", -1)) >= 0:   # the way it is climbed (either way: they are the same up and down)
				joints.append({"point": (Vector3(one.at) + (line[0] as Vector3)) * VehicleDesign.GRID, "axis": (line[1] as Vector3).normalized(),
					"radius": VehicleDesign.GRID * 1.4, "slides": true})
				continue
			for end: Array in UnpBuild.get_shape_couplings(one.shape, one.turn, int(one.get("setup", 0))):
				joints.append(_coupling_mark(end, Vector3(one.at) * VehicleDesign.GRID))
			if not UnpBuild.is_joint(one.shape):
				continue
			if info.joint == &"carriage":
				joints.append(_slide_mark((Vector3(one.at) + (line[0] as Vector3)) * VehicleDesign.GRID, line[1], int(one.turn)))
				continue
			var size := UnpBuild.get_shape_size(one.shape, one.turn)
			joints.append(_turn_mark((Vector3(one.at) + (line[0] as Vector3)) * VehicleDesign.GRID, line[1], info.joint == &"servo",
				float(info.low), float(info.high), size.x * size.y * size.z > 1, int(one.turn)))
	stage.show_ghost_turns(joints)


func refresh_tools() -> void:
	if ui == null or design == null:
		return
	ui.show_tool(tool, mirror_menu, paint_menu, part, design.shift)
	ui.show_hints(tool, _pasting)
	_show_mirror()


func _show_settings() -> void:
	stage.set_background(str(Settings.get_value("editor", "background")), _player.camera if _area_frame.is_valid() else null)
	stage.set_grid(bool(Settings.get_value("editor", "grid")))
	stage.set_glass_lines(bool(Settings.get_value("editor", "placement_indicators")))
	ui.tools.set_color(int(Settings.get_value("editor", "paint")))
	ui.show_settings()
	_show_turns()
	_show_ends()
	refresh_tools()
