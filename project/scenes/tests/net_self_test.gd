extends Node
## Automated multiplayer check (run by tools/run_tests.ps1):
##   godot --headless --path project res://scenes/tests/net_self_test.tscn -- --default-settings
## Hosts a world and starts two more copies of the game that join it on this computer, through
## LocalTransport instead of Steam (steam_check.tscn tries that). Together they walk, change the
## weather, hand the world over, lose their host without warning, go back to an earlier state, remove
## one another and close the server; and no two of them may ever have the ball (WorldShare). Steps are
## kept in order with small files in user://test_net. Prints "NET SELF TEST PASS" and exits 0, or lists failures.

const FOLDER := "user://test_net"
const PATIENCE := 45.0
const SERVO_AT := Vector3i(40, 1, 40)   # a part with options, away from what is built wildly

var _who := "m"            # m: starts as the host and runs the test; a, b: the other two
var _failures: PackedStringArray = []
var _world: Node
var _pids := {}


func _ready() -> void:
	var port := 0
	var own_port := 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--role="):
			_who = arg.trim_prefix("--role=")
		elif arg.begins_with("--port="):
			port = int(arg.trim_prefix("--port="))
		elif arg.begins_with("--own-port="):
			own_port = int(arg.trim_prefix("--own-port="))
	SaveSystem.root = "user://test_net_saves_" + _who   # never touch real saves
	Storage.use_trash = false
	VehicleLibrary.root = "user://test_net_builds_" + _who
	if _who == "m":
		for file in DirAccess.get_files_at(FOLDER) if DirAccess.dir_exists_absolute(FOLDER) else PackedStringArray():
			DirAccess.remove_absolute(FOLDER.path_join(file))
		DirAccess.make_dir_recursive_absolute(FOLDER)
		for who in ["a", "b", "m"]:   # left by a test that was broken off
			SaveSystem.root = "user://test_net_saves_" + who
			for slot in SaveSystem.list_slots():
				SaveSystem.delete_slot(slot.slot)
		own_port = randi_range(20000, 45000)
	Net.transport = LocalTransport.new(own_port, {"m": "Maker", "a": "Ada", "b": "Ben"}[_who])
	Net.put_out.connect(func(why: String) -> void: _say("out_" + _who, why))   # Maker tells, if nobody comes
	match _who:
		"m": await _run_maker(own_port)
		"a": await _run_ada(port)
		"b": await _run_ben(port)
	for slot in SaveSystem.list_slots():
		SaveSystem.delete_slot(slot.slot)
	DirAccess.remove_absolute(SaveSystem.root)
	_forget_builds()
	if _who == "m":
		for who in ["a", "b"]:
			if not _failures.is_empty() and FileAccess.file_exists(FOLDER.path_join("out_" + who)):
				_failures.append("%s was put out: %s" % [who, await _hear("out_" + who)])
		print("NET SELF TEST %s" % ("PASS" if _failures.is_empty() else "FAIL\n  - " + "\n  - ".join(_failures)))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(ok: bool, text: String) -> void:
	if not ok:
		_failures.append("%s: %s" % [_who, text])
		_say("failed_%s_%d" % [_who, _failures.size()], text)


## Those of the others.
func _take_failures() -> void:
	for file in DirAccess.get_files_at(FOLDER):
		if file.begins_with("failed_") and not file.begins_with("failed_m"):
			_failures.append("%s: %s" % [file, FileAccess.open(FOLDER.path_join(file), FileAccess.READ).get_var()])


func _say(step: String, what: Variant = true) -> void:
	var file := FileAccess.open(FOLDER.path_join(step + ".tmp"), FileAccess.WRITE)
	file.store_var(what)
	file.close()
	DirAccess.rename_absolute(FOLDER.path_join(step + ".tmp"), FOLDER.path_join(step))


## Waits for another's step and returns what they said, or null.
func _hear(step: String, patience := PATIENCE) -> Variant:
	var path := FOLDER.path_join(step)
	if not await _until(func() -> bool: return FileAccess.file_exists(path), "waited in vain for '%s'" % step, patience):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	while file == null:   # just being renamed
		await get_tree().process_frame
		file = FileAccess.open(path, FileAccess.READ)
	return file.get_var()


func _until(done: Callable, problem: String, patience := PATIENCE) -> bool:
	var give_up := Time.get_ticks_msec() + int(patience * 1000.0)
	while not done.call():
		if Time.get_ticks_msec() > give_up:
			_check(false, problem)
			return false
		await get_tree().process_frame
	return true


func _open_world() -> void:
	_world = load("res://scenes/world/world.tscn").instantiate()
	add_child(_world)
	await _until(func() -> bool: return _world.is_loaded(), "the world didn't load", 60.0)


func _join(port: int, password := "storm") -> String:
	Net.join.call_deferred(port, password)
	var problem: String = await Net.join_ended
	if password != "storm":
		return problem
	_check(problem.is_empty(), "joining failed: " + problem)
	if problem.is_empty():
		Game._session = {"shared": true}
		await _open_world()
	return problem


## Maker plays for nation 1, Ada for 2 and Ben for 3, and everybody who hosts knows.
func _same_nations(host: String) -> void:
	var known: Array = _world.shared.all_nations().values()
	known.sort()
	_check(known == [1, 2, 3], "%s knows other nations: %s" % [host, _world.shared.all_nations()])


## Someone who comes for the first time stands at the vehicle editor and chooses a nation.
func _first_time(id: int) -> void:
	var editor: Array = _world.editor_stations.serialize()[0]
	var at: PackedFloat64Array = _world.physics_world.to_world(_world.player.feet_position())
	_check(Vector2(at[0] - editor[0], at[2] - editor[2]).length() < 12.0, "a new player starts at %s, not at the vehicle editor at %s" % [at, editor])
	_check(_world.nation == 0, "a new player has nation %d already" % _world.nation)
	_world.join_nation(id)


## The same world, with the same things standing in it.
func _same_world(theirs: Variant, when: String) -> void:
	_check(theirs == _world.editor_stations.serialize() and _world.editor_stations.count() == 1, "%s: the vehicle editor is at %s for them, not %s" % [when, theirs, _world.editor_stations.serialize()])


func _sent_bytes() -> int:
	return int((multiplayer.multiplayer_peer as ENetMultiplayerPeer).host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA))


## What became of the towns.
func _ruins() -> String:
	var ruins: Dictionary = _world.structures.serialize()
	ruins.fallen.sort()
	return JSON.stringify(ruins)


## One of such a kind in the towns closest to the start.
func _structure(kind: String) -> PackedInt64Array:
	var here := (_world.physics_world as UnpPhysicsWorld).to_world(_world.player.feet_position())
	return PackedInt64Array(_world.structures.find_kind([kind], here[0], here[2]).ids)


## Whether this copy is the world, on disk as well as here, in this turn.
func _has_ball(turn: int) -> bool:
	var saved: Dictionary = SaveSystem.load_world(_world.slot).share
	_check(saved.ball == _world.shared.share.ball and saved.turn == _world.shared.share.turn, "what is saved about the ball isn't true: %s, %s" % [saved, _world.shared.share])
	return _world.shared.share.ball and _world.shared.share.turn == turn


## Closes the world here, as if going back to the menu.
func _leave_scene() -> void:
	_world.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


## Reason why this player was put out of the world.
func _until_put_out() -> String:
	var reason := [""]
	Net.put_out.disconnect(_world._back_to_menu)
	Net.put_out.connect(func(why: String) -> void: reason[0] = why, CONNECT_ONE_SHOT)
	await _until(func() -> bool: return not reason[0].is_empty(), "wasn't put out")
	await _leave_scene()
	return reason[0]


## Makes a van (or what `build_in` makes) in front of the vehicle editor, `right` metres beside its
## middle. Returns its id, 0 if it couldn't be made.
func _make_van(title: String, right: float, build_in := TestVan.build_in) -> int:
	var build := UnpBuild.new()
	build.begin()
	build_in.call(build)
	build.end(1)
	var area: Transform3D = _world.editor_stations.area_of(0) * Transform3D(Basis(), Vector3(right - 1.0, 0.3, -4.0))
	var problem: String = await _world.vehicles.spawn(title, build.to_bytes(), func() -> Transform3D: return area, func() -> Dictionary: return {"feet": area * Vector3(0.0, 0.0, 5.0), "look": area.basis.z})
	_check(problem.is_empty(), "%s wasn't made: %s" % [title, problem])
	for vehicle: Vehicle in _world.vehicles.all():
		if vehicle.title == title:
			return vehicle.id
	return 0


## What this copy knows about the vehicles: id -> [place, used].
func _vehicles() -> Dictionary:
	var out := {}
	for vehicle: Vehicle in _world.vehicles.all():
		out[vehicle.id] = [Array(vehicle.get_place()), Array(vehicle.used)]
	return out


# Driving: Maker's truck, with Ada at the wheel.

func _drive_as_maker(ada: int) -> void:
	var truck: Vehicle = _world.vehicles.get_vehicle(await _make_van("Maker's truck", _free_lane(), TestTruck.build_in))
	if truck == null:
		return
	await get_tree().create_timer(1.0).timeout
	_say("truck", truck.id)
	await _until(func() -> bool: return truck.driver() == ada, "Maker doesn't see Ada sit down in the truck")
	_check(truck.holder == ada, "the driver doesn't hold the truck")
	_check(not _world.seating.sit(truck, 0), "Maker could sit down on Ada's lap")
	var seat_key := LogicKeys.key_of(truck.machines.info.seats[0].at)
	_check(truck.tip_of(seat_key) == "Driver's Seat: Ada", "The tip of the seat Ada is in: %s" % truck.tip_of(seat_key))
	var from := truck.frame().origin
	_say("m_drive")
	await _until(func() -> bool: return truck.machines.throttle > 0.9 and truck.machines.rpm(0) > 700.0, "the engine doesn't turn for Maker as Ada drives")
	if not await _until(func() -> bool: return truck.frame().origin.distance_to(from) > 3.0, "the truck doesn't go for Maker as Ada drives"):
		_check(false, "it went %.2f m, %d rpm, wheels %s, in world %d" % [truck.frame().origin.distance_to(from), truck.machines.rpm(0), range(4).map(func(i: int) -> Dictionary: return truck.machines.wheel_state(i)), _world.config.seed])
	await _until(func() -> bool: return truck.machines.picked == 2, "Maker doesn't get the gear Ada picks")
	var other: OtherPlayer = _world.shared.get_other(ada)
	var seat: Dictionary = truck.seat_place(0)
	var off := other.feet.distance_to(truck.drawn_frame(seat.body) * (seat.frame as Transform3D).origin)
	_check(other.rig().seated and off < 0.15, "Ada isn't drawn in the seat (%.2f m off, seated %s)" % [off, other.rig().seated])
	_same_vehicles(await _hear("a_drove"), "Ada, having driven")
	# Both at once: Maker is in it, and Ada sits down before she has heard of it.
	await _until(func() -> bool: return truck.driver() == Vehicle.FREE, "Maker doesn't see Ada get out")
	_check(truck.tip_of(seat_key) == "Driver's Seat: Free", "The tip of the free seat: %s" % truck.tip_of(seat_key))
	_check(_world.seating.sit(truck, 0), "Maker can't sit down in the free seat")
	_check(truck.tip_of(seat_key).is_empty(), "The tip of one's own seat: %s" % truck.tip_of(seat_key))
	_say("m_sat")
	_check(await _hear("a_put_out") == true, "Ada kept a seat that Maker was in first")
	_check(_world.seating.is_driving(), "Maker lost the seat to Ada")
	_world.seating.leave()
	_world.vehicles.remove(truck.id)


## How far to the right a truck has no tree in front of it for 25 m. Maker's van was pushed the other way.
func _free_lane() -> float:
	var area: Transform3D = _world.editor_stations.area_of(0)
	for right: float in range(-5, -40, -3):
		var free := true
		for ahead: float in range(0, 30, 4):
			var at: PackedFloat64Array = _world.physics_world.to_world(area * Vector3(right, 0.0, -ahead))
			free = free and _world.surface.get_trees(at[0], at[2], 4.0).is_empty() and _world.surface.get_structures_in([at[0], at[2], 3.0, 3.0, 0.0]).is_empty()
		if free:
			return right
	return -5.0


func _drive_as_ada() -> void:
	var id: int = await _hear("truck")
	await _until(func() -> bool: return _world.vehicles.get_vehicle(id) != null and _world.vehicles.is_loaded(), "Ada doesn't get the truck")
	var truck: Vehicle = _world.vehicles.get_vehicle(id)
	if truck == null:
		return
	var seating: Seating = _world.seating
	_check(seating.sit(truck, 0), "Ada can't sit down in the truck")
	await _hear("m_drive")
	Input.action_press(&"move_forward")
	truck.machines.pick(1)
	await get_tree().create_timer(3.0).timeout
	Input.action_release(&"move_forward")
	Input.action_press(&"handbrake")
	await get_tree().create_timer(3.0).timeout
	Input.action_release(&"handbrake")
	_check(seating.is_driving(), "Ada was put out of the seat")
	_say("a_drove", _vehicles())
	await get_tree().create_timer(1.0).timeout
	seating.leave()
	await _hear("m_sat")
	await _until(func() -> bool: return truck.driver() == Net.host_member, "Ada doesn't see Maker in the seat")
	truck.seated.clear()
	_check(seating.sit(truck, 0), "Ada can't sit down in a seat she takes for free")
	await _until(func() -> bool: return not seating.is_seated(), "Ada isn't told that the seat was taken")
	_say("a_put_out", not seating.is_seated() and truck.driver() == Net.host_member)
	await _until(func() -> bool: return _world.vehicles.count() == 1, "Maker's truck is still here")


func _same_vehicles(theirs: Dictionary, when: String) -> void:
	var mine := _vehicles()
	_check(theirs.keys() == mine.keys(), "%s: other vehicles, %s, not %s" % [when, theirs.keys(), mine.keys()])
	for id: int in theirs:
		if mine.has(id):
			var a: Array = theirs[id][0]
			var b: Array = mine[id][0]
			var off := Vector3(a[0] - b[0], a[1] - b[1], a[2] - b[2]).length()
			_check(off < 0.15 and theirs[id][1] == mine[id][1], "%s: a vehicle is %.2f m off, %s is open, not %s" % [when, off, theirs[id][1], mine[id][1]])


func _forget_builds() -> void:
	VehicleLibrary.forget_current()
	DirAccess.remove_absolute(VehicleLibrary.root)


## Changes the vehicle in the editor again and again, at the same places as the other one does.
func _build_wildly(seed_of: int) -> void:
	var editor: VehicleEditor = _world.vehicle_editor
	var chance := RandomNumberGenerator.new()
	chance.seed = seed_of
	for i in 150:
		if i % 7 == 6:
			editor.design.undo()
		elif i % 31 == 30:
			editor.design.redo()
		else:
			editor.design.edit(func(build: UnpBuild) -> void:
				for k in 4:
					var at := Vector3i(chance.randi_range(0, 7), chance.randi_range(1, 4), chance.randi_range(0, 7))
					var there := build.get_part(at)
					if there.is_empty():
						build.place(at, chance.randi_range(0, UnpBuild.get_shapes().size() - 1), chance.randi_range(0, UnpBuild.get_turns() - 1), 0, 0, chance.randi() & 0xFFFFFF)
					elif k % 2 == 0:
						build.remove(there.at)
					else:
						build.set_paint(there.at, 0, chance.randi() & 0xFFFFFF))
		await get_tree().process_frame


# Building one vehicle together: Maker's, with Ada. (Ben only hears that there are editors open.)

func _build_as_maker(ada: int) -> void:
	var editor: VehicleEditor = _world.vehicle_editor
	var building: SharedBuild = _world.shared.building
	_world.editor_stations.opened.emit(0)
	editor.design.edit(func(build: UnpBuild) -> void:   # more than fits into one message
		for i in 9000:
			build.place(Vector3i(i % 30, 10 + i / 900, i / 30 % 30), 0, 0, 0, 0, randi() & 0xFFFFFF))
	editor.area_wanted.emit(Vector3i(400, 350, 450))   # the host makes the building area smaller, for all
	_say("m_edits")
	await _until(func() -> bool: return building.why_not_invite(ada).is_empty(), "Maker can't invite Ada: " + building.why_not_invite(ada))
	building.invite(ada)
	var seen: int = await _hear("a_watched")
	_check(seen == editor.design.build.get_fingerprint(), "Ada could change a locked vehicle, or sees another one")
	building.set_unlocked(true)
	_say("m_unlocked")
	await _build_wildly(1)
	await _until(func() -> bool: return building.looks.has(ada), "Maker doesn't see where Ada looks")
	editor.design.edit(func(build: UnpBuild) -> void: build.place(SERVO_AT, PartCatalog.number_of(&"servo"), 0, 0, 0, 0xFFFFFF))
	editor.design.set_setting(SERVO_AT, &"speed", 77.0)
	_say("m_built")
	await _hear("a_built")
	await get_tree().create_timer(1.0).timeout
	_say("m_print", editor.design.build.get_fingerprint())
	await _hear("a_away")
	_check(building.guests.get(ada, {}).get("state") == "away", "Ada isn't away: %s" % [building.guests])
	_check(is_equal_approx(float(editor.design.get_setting(SERVO_AT, &"strength")), 12.0), "Ada's change of an option didn't come to Maker")
	await _build_wildly(3)
	_say("m_print_2", editor.design.build.get_fingerprint())
	await _hear("a_returned")
	editor.design.reset()
	_check(not building.unlocked, "another vehicle isn't locked at first")
	await _hear("a_sees_new")
	building.remove(ada)
	await _hear("a_own")
	editor.close()


func _build_as_ada() -> void:
	var editor: VehicleEditor = _world.vehicle_editor
	var building: SharedBuild = _world.shared.building
	await _hear("m_edits")
	_world.editor_stations.opened.emit(0)
	await _until(func() -> bool: return _world.editor_stations.size_of(0) == Vector3i(400, 350, 450) and editor.design.area == Vector3i(400, 350, 450), "Ada's vehicle editor didn't get the size the host set")
	editor.area_wanted.emit(Vector3i(100, 100, 100))   # not hers to change
	_check(_world.editor_stations.size_of(0) == Vector3i(400, 350, 450), "A guest changed the size of a vehicle editor")
	var own := editor.design
	own.edit(func(build: UnpBuild) -> void: build.place(Vector3i(1, 0, 0), 0, 0, 0, 0, 0xFF0000))
	await _until(func() -> bool: return not building.invitations.is_empty(), "Ada wasn't invited")
	if building.invitations.is_empty():
		return
	building.join(building.invitations.keys()[0])
	await _until(func() -> bool: return editor.is_visiting(), "Ada doesn't get Maker's vehicle")
	_check(not editor.design.edit(func(build: UnpBuild) -> void: build.remove(Vector3i(0, 10, 0))), "Ada could change a locked vehicle")
	_say("a_watched", editor.design.build.get_fingerprint())
	await _until(func() -> bool: return building.visit.unlocked, "Ada isn't told that she may build")
	await _build_wildly(2)
	await _until(func() -> bool: return building.visit.pending.is_empty(), "Ada's changes don't come back", 15.0)
	_say("a_built")
	var theirs: int = await _hear("m_print")
	# Maker's last changes may still be on their way to her (a slow computer): they must arrive.
	await _until(func() -> bool: return theirs == editor.design.build.get_fingerprint(), "Maker and Ada don't have the same vehicle", 15.0)
	_check(building.visit.pending.is_empty(), "Ada's changes are still on their way (%d)" % building.visit.pending.size())
	await _until(func() -> bool: return is_equal_approx(float(editor.design.get_setting(SERVO_AT, &"speed")), 77.0), "Ada doesn't see Maker's option of a part")
	editor.set_tool(VehicleEditor.Tool.TUNE)
	editor.change_setting(SERVO_AT, &"strength", 12.0)
	await _until(func() -> bool: return building.visit.extras_pending.is_empty(), "Ada's change of an option doesn't come back")
	_check(is_equal_approx(float(editor.design.get_setting(SERVO_AT, &"strength")), 12.0), "Ada's change of an option was lost")
	editor.close()
	_say("a_away")
	theirs = await _hear("m_print_2")
	_world.editor_stations.opened.emit(0)
	_check(not editor.is_visiting() and building.visit.get("state") == "away", "Ada didn't come back to her own vehicle first")
	building.join(building.visit.host)
	await _until(func() -> bool: return editor.is_visiting(), "Ada can't go back")
	_check(theirs == editor.design.build.get_fingerprint(), "Ada doesn't see what was built while she was away")
	_say("a_returned")
	await _until(func() -> bool: return editor.design.build.get_count() == 1 and editor.design.locked, "Ada doesn't see Maker's other vehicle")
	_say("a_sees_new")
	await _until(func() -> bool: return not editor.is_visiting(), "Ada wasn't removed")
	_check(editor.design == own and own.build.get_count() == 2, "Ada's own vehicle isn't as it was")
	editor.close()
	_say("a_own")


# ------------------------------------------------------------------ the three

func _run_maker(port: int) -> void:
	_check_host_choice()
	await _open_world()
	_world.weather.start_calm()
	var problem: String = await Net.host({"most": 3, "password": "storm", "persistent": true, "moves": true})
	if not problem.is_empty():
		_check(false, problem)
		return
	_world.join_nation(1)
	for who in ["a", "b"]:
		_pids[who] = OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"--log-file", ProjectSettings.globalize_path("user://test_net_%s.log" % who),   # what went wrong for them
			"res://scenes/tests/net_self_test.tscn", "--", "--default-settings", "--role=" + who, "--port=%d" % port,
			"--own-port=%d" % (port + (1 if who == "a" else 2))])
	if await _until(func() -> bool: return Net.others().size() == 2, "the others didn't join", 90.0):
		await _test_together(port)
	else:   # what they know about it
		await get_tree().create_timer(5.0).timeout
		_take_failures()
		for who: String in _pids:
			print("%s: %s" % [who, "still running" if OS.is_process_running(_pids[who]) else "ended with %d" % OS.get_process_exit_code(_pids[who])])
			if FileAccess.file_exists(FOLDER.path_join("out_" + who)):
				print("%s was put out: %s" % [who, await _hear("out_" + who)])
		print("known to Maker: ", Net.roster)
	for who: String in _pids:
		if OS.is_process_running(_pids[who]):
			OS.kill(_pids[who])


## Which computer should host (Net.host_score): the host keeps the world unless another is much
## stronger; nothing odd that arrives ever counts in favour of a computer.
func _check_host_choice() -> void:
	var fine := {"ping": 30, "fps": 60, "work": 6.0}
	var struggling := {"ping": 0, "fps": 28, "work": 30.0}
	var score := func(of: Dictionary, bench: float, hosting: bool) -> float:
		var with := of.duplicate()
		with["bench"] = bench
		return Net.host_score(with, hosting)
	_check(score.call(fine, 1000.0, true) > score.call(fine, 1000.0, false) + Net.BETTER, "an equal computer would take the world")
	_check(score.call(fine, 2000.0, false) < score.call(fine, 1000.0, true), "a computer twice as strong would take it from a host who runs well")
	_check(score.call(fine, 4000.0, false) > score.call(fine, 1000.0, true) + Net.BETTER, "a computer four times as strong wouldn't take it")
	_check(score.call(fine, 2000.0, false) > score.call(struggling, 1000.0, true) + Net.BETTER, "a stronger computer wouldn't help a struggling host")
	var odd := Net._read_stats(null, "x", NAN, INF)
	_check(odd.fps == 0 and odd.work == 1000.0 and odd.bench == 0.0, "odd numbers came through: %s" % odd)
	_check(Net.host_score(odd, false) < score.call(fine, 1000.0, true) and is_finite(Net.host_score(odd, false)), "odd numbers would take the world")
	_check(is_finite(Net.host_score({"ping": 0, "fps": 0, "work": 0.0, "bench": -5.0}, false)), "a broken score isn't a number")


func _test_together(port: int) -> void:
	_same_world(await _hear("a_there", 90.0), "Ada")
	_same_world(await _hear("b_there", 90.0), "Ben")
	await _until(func() -> bool: return _world.shared.all_nations().size() == 3, "Maker doesn't hear which nations the others chose")
	_same_nations("Maker")

	# Walking.
	_sent_bytes()
	var started := Time.get_ticks_msec()
	_say("walk")
	var there: Variant = await _hear("a_walked")
	print("host sent %.1f kB/s to two players while one walked" % (_sent_bytes() / 1.024 / (Time.get_ticks_msec() - started)))
	if there == null:
		_take_failures()
		return
	await get_tree().create_timer(0.5).timeout
	var ada: OtherPlayer = _world.shared.get_other(there.member)
	var place: Array = there.place
	_check(ada != null and Vector3(ada.place[0] - place[0], ada.place[1] - place[1], ada.place[2] - place[2]).length() < 0.2,
		"Ada is seen somewhere else than she is")
	_check(there.moved > 1.5, "Ada didn't get anywhere (%.1f m)" % there.moved)

	# Chat: Local and Global, typing, Global switched off.
	_say("chat")
	await _hear("a_chatted")
	var chat: Chat = _world.hud.chat
	var has_line := func(channel: int, text: String) -> bool:
		return chat._lines[channel].any(func(line: Array) -> bool: return str(line[1]).contains(text))
	await _until(func() -> bool: return has_line.call(Chat.Channel.LOCAL, "Hello there") and has_line.call(Chat.Channel.GLOBAL, "To everyone"), "Ada's chat didn't come")
	_check(_world.hud.name_tags._said.has(there.member), "what Ada said doesn't show over her")
	await _until(func() -> bool: return ada.typing, "Maker doesn't see that Ada is typing")
	Net.set_server_option("global_chat", false)
	_say("m_chat_seen")
	await _hear("a_chat_off")
	await get_tree().create_timer(1.0).timeout
	_check(not has_line.call(Chat.Channel.GLOBAL, "Not allowed"), "Global chat came through while it is off")
	Net.set_server_option("global_chat", true)
	# Voice: what Ada's microphone would give comes out at her head here.
	_say("listen")
	await _until(func() -> bool: return ada.talking and _world.shared.voice._voices.has(there.member), "Maker doesn't hear Ada talk")
	await _until(func() -> bool: return ada.rig()._mouth > 0.3, "Ada's mouth doesn't move as she talks")
	await _until(func() -> bool: return not ada.talking, "Ada still seems to talk after she stopped")
	await _until(func() -> bool: return ada.rig()._mouth < 0.01, "Ada's mouth stays open after she stopped")

	# Vehicles: one made, pushed and opened here, one made and taken away by Ada.
	var van: int = await _make_van("Maker's van", 0.0)
	if van != 0:
		var made: Vehicle = _world.vehicles.get_vehicle(van)
		var home: Vector3 = _world.player.feet_position()
		_world.player.spawn(made.frame() * Vector3(1.0, 0.25, 2.0))   # in it: then Maker is the nearest
		await get_tree().create_timer(2.5).timeout
		_check(made.holder == Net.member, "the one in the van doesn't hold it")
		_world.vehicles._set_used(made, 1 if made.info(1).joint == TestVan.DOOR_PIVOT else 2, 1)
		_world.physics_world.apply_impulse(made.bodies[0], _world.physics_world.get_upright(_world.player.feet_position()) * Vector3(9000.0, 3000.0, 0.0))
		var at_first: PackedFloat64Array = made.get_place()
		await get_tree().create_timer(3.5).timeout
		var then := made.get_place()
		_world.player.spawn(home)
		_check(Vector2(then[0] - at_first[0], then[2] - at_first[2]).length() > 0.3, "the van didn't move when pushed")
	_say("van", van)
	_same_vehicles(await _hear("a_van"), "Ada")
	_say("m_compared")
	var hers: int = await _hear("a_made")
	await _until(func() -> bool: return _world.vehicles.get_vehicle(hers) != null, "Maker doesn't see Ada's van")
	_say("m_sees")
	await _hear("a_removed")
	await _until(func() -> bool: return _world.vehicles.count() == 1, "Ada's van is still here")
	await _drive_as_maker(there.member)

	await _build_as_maker(there.member)

	# Time and weather.
	_world.weather.choose({"cloud": 0.7, "rain": 0.0, "fog": 0.6}, true)
	_world.set_time_of_day(0.8)
	_world.structures.fall(_structure("House") + _structure("Street Lamp"))
	_say("weather")
	var ben: Variant = await _hear("b_weather")
	_check(absf(ben.time - _world.time_of_day) * _world.config.cycle_minutes * 60.0 < 6.0, "Ben's clock is off (%.3f, %.3f)" % [ben.time, _world.time_of_day])
	_check(absf(ben.cloud - 0.7) < 0.02 and absf(ben.fog - 0.6) < 0.02, "Ben doesn't see the weather Maker set (%s)" % ben)
	_same_vehicles(ben.vehicles, "Ben")
	await _until(func() -> bool: return _ruins() == ben.ruins, "Maker and Ben don't see the same ruins: %s, not %s" % [ben.ruins, _ruins()], 15.0)
	_check(_world.structures.serialize().fallen.size() == 3, "Ben ran over a fence, and Maker has %s" % _ruins())
	_check(ben.own == 0, "Ben took Maker's weather for his own")

	# Two menus open don't stop the world.
	Game.toggle_pause()
	_check(not get_tree().paused, "a menu stopped the shared world")
	Game.toggle_pause()

	_say("cut")
	# Ben alone is cut off. He takes himself for the new host at first, but nobody comes to him.
	await _hear("b_back", 90.0)
	_check(Net.role == Net.Role.HOST and _has_ball(1), "Maker lost the world when only Ben was cut off")
	await _until(func() -> bool: return Net.others().size() == 2, "Ben didn't come back")

	# Handing over, as planned.
	_check(_world.shared.share.name == "Maker's server" and _has_ball(1), "the server isn't as it should be: %s" % _world.shared.share)
	Net.hand_over(there.member)
	await _until(func() -> bool: return Net.role == Net.Role.GUEST and Net.host_member == there.member and Net.connected, "Ada isn't the host")
	_check(_world.shared.share.turn == 2 and not _has_ball(2), "Maker still has the ball")
	_check(Net.can_manage(), "Maker isn't an admin any more")
	await _until(func() -> bool: return Net.others().size() == 2, "not everyone followed to Ada")
	_say("m_handed_over")
	_check(not _world.save_game(), "a guest could save the world")
	_check(await _hear("a_hosts") == true, "Ada didn't take over")
	await _hear("b_followed")

	# The host is gone without a word.
	OS.kill(_pids["a"])
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "nobody took over from Ada")
	await _until(func() -> bool: return Net.others().size() == 1, "Ben didn't come along")
	_say("ada_gone")
	_same_world(await _hear("b_still_there"), "Ben without Ada")
	var ruins: String = await _hear("b_ruins")
	_check(ruins == _ruins(), "Ben without Ada sees other ruins: %s, not %s" % [ruins, _ruins()])
	_same_vehicles(await _hear("b_vehicles"), "Ben without Ada")

	_check(_has_ball(3), "Maker has taken over without the ball")
	var after_ada: float = _world.time_of_day
	await _until(func() -> bool: return Net.stats.size() == 2 and Net.stats.values().all(func(of: Dictionary) -> bool: return of.fps > 0), "nobody measures")

	# Leaving: a persistent world goes to Ben.
	await Net.leave()
	_check(Net.role == Net.Role.ALONE and _world.editor_stations.count() == 1, "leaving didn't leave the world as it was")
	_check(not _has_ball(3), "Maker left with the ball")
	var copy := SaveSystem.load_world(_world.slot)
	_check(not WorldShare.why_not(copy.share).is_empty() and copy.share.admin, "Maker's copy could be opened: %s" % copy.share)
	_say("m_left")
	await _hear("b_hosts")
	await _leave_scene()
	await _join(port + 2)
	_check(Net.role == Net.Role.GUEST and _world.player.feet_position().is_finite(), "Maker isn't Ben's guest")
	_check(_world.nation == 1, "Maker came back and has nation %d, not 1" % _world.nation)
	_check(SaveSystem.list_slots().size() == 1, "Maker has several copies of one world")

	# Back to how it was when Maker handed it to Ben, who has changed the time since.
	var old: Array = _world.shared.share.history.filter(func(entry: Dictionary) -> bool: return entry.turn == 3)
	_check(old.size() == 1 and Net.recoverable.has(old[0].token), "Maker's turn isn't in the history: %s" % [_world.shared.share.history])
	_check(absf(_world.time_of_day - 0.3) < 0.05, "Maker doesn't see Ben's time")
	if old.size() == 1:
		Net.recover(old[0].token)
		await _until(func() -> bool: return _world.shared.share.turn == 5, "nothing was recovered")
		_check(absf(_world.time_of_day - after_ada) < 0.05, "the recovered world isn't the old one (%.2f)" % _world.time_of_day)
	_say("m_back")
	await _hear("b_tried")
	_check(Net.role == Net.Role.GUEST, "Ben removed Maker without being an admin")

	# An admin removes the host: the world comes here.
	Net.remove_player(Net.host_member)
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "Maker didn't get the world from Ben")
	_check(_has_ball(6), "Maker got the world without the ball")
	await _hear("b_again", 90.0)
	Net.remove_player(Net.others()[0])
	await _until(func() -> bool: return Net.others().is_empty(), "Ben couldn't be removed")
	await _hear("b_out")
	await Net.close()
	_check(Net.role == Net.Role.ALONE and _has_ball(6), "closing the server lost the world")
	await _until(func() -> bool: return not OS.is_process_running(_pids["b"]), "Ben didn't come to an end")
	_check(OS.get_process_exit_code(_pids["b"]) == 0, "Ben had failures")
	_take_failures()
	for file in DirAccess.get_files_at(FOLDER):
		DirAccess.remove_absolute(FOLDER.path_join(file))
	DirAccess.remove_absolute(FOLDER)


func _run_ada(port: int) -> void:
	_check(await _join(port, "wrong") == "The password is wrong.", "a wrong password was let in")
	var how := [""]
	Net.join_progress.connect(func(text: String, _part: float) -> void: how[0] = text)
	await _join(port)
	_check(how[0].begins_with("Creating"), "the map was sent instead of made from the seed")
	_first_time(2)
	_say("a_there", _world.editor_stations.serialize())
	await _hear("walk")
	var physics: UnpPhysicsWorld = _world.physics_world
	var before: Vector3 = _world.player.feet_position()
	Input.action_press(&"move_back")
	await get_tree().create_timer(1.5).timeout
	Input.action_release(&"move_back")
	await get_tree().create_timer(0.7).timeout
	_say("a_walked", {"member": Net.member, "place": Array(physics.to_world(_world.player.feet_position())), "moved": before.distance_to(_world.player.feet_position())})
	await _hear("chat")
	var chat: Chat = _world.hud.chat
	chat._tab = Chat.Channel.LOCAL
	chat._send("Hello there")
	chat._tab = Chat.Channel.GLOBAL
	chat._send("To everyone")
	chat.open()
	chat._choose(Chat.Channel.LOCAL)
	chat._input.text = "typing"
	_say("a_chatted")
	await _hear("m_chat_seen")
	chat.close()
	await _until(func() -> bool: return not Chat.global_allowed(), "Ada isn't told that Global chat is off")
	Net.send(SharedWorld.Kind.CHAT, Chat.write(7, Chat.Channel.GLOBAL, "Not allowed"))   # as if from an older game
	_say("a_chat_off")
	await _hear("listen")
	var rate := AudioServer.get_mix_rate()
	for part in 50:   # a second of a tone, as a microphone would give it
		var tone := PackedVector2Array()
		for i in int(rate * 0.02):
			var sample := sin(TAU * 440.0 * (part * rate * 0.02 + i) / rate) * 0.3
			tone.append(Vector2(sample, sample))
		_world.shared.voice.feed(tone)
		await get_tree().create_timer(0.02).timeout
	var van: int = await _hear("van")
	await _until(func() -> bool: return _world.vehicles.get_vehicle(van) != null and _world.vehicles.is_loaded(), "Ada doesn't get the van")
	_check(not _world.vehicles.may_remove(_world.vehicles.get_vehicle(van)), "Ada could remove Maker's van")
	await get_tree().create_timer(2.5).timeout
	_say("a_van", _vehicles())
	await _hear("m_compared")
	var own: int = await _make_van("Ada's van", -6.0)   # Maker's was pushed the other way
	_say("a_made", own)
	await _hear("m_sees")
	_world.vehicles.remove(own)
	_say("a_removed")
	await _drive_as_ada()
	await _build_as_ada()
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "Ada was never made host", 90.0)
	await _until(func() -> bool: return Net.others().size() == 2, "not everyone came to Ada")
	await _hear("m_handed_over")
	_check(_has_ball(2), "Ada hosts without the ball")
	_same_nations("Ada")
	for slot in SaveSystem.list_slots():   # she won't get to do it later
		SaveSystem.delete_slot(slot.slot)
	DirAccess.remove_absolute(SaveSystem.root)
	_forget_builds()
	_say("a_hosts", _failures.is_empty())
	await get_tree().create_timer(60.0).timeout   # ended by Maker


func _run_ben(port: int) -> void:
	await _join(port)
	_first_time(3)
	_say("b_there", _world.editor_stations.serialize())
	await _hear("weather", 90.0)
	await get_tree().create_timer(1.0).timeout
	_world.structures.fall(_structure("Fence"))
	_say("b_weather", {"ruins": _ruins(), "time": _world.time_of_day, "cloud": _world.weather.here.cloud, "fog": _world.weather.here.fog, "own": _world.weather.choices.size(), "vehicles": _vehicles()})
	await _hear("cut")
	var usual := [Net.follow_for, Net.wait_for_rejoin]
	Net.follow_for = 3.0
	Net.wait_for_rejoin = 4.0
	Net.transport.cut = true
	Net.transport.present = [port, port + 1] as Array[int]
	multiplayer.multiplayer_peer.close()
	Net._on_lost()
	_check((await _until_put_out()).begins_with("Your connection to the others broke"), "Ben wasn't told that he is cut off")
	_check(not SaveSystem.share_of(SaveSystem.list_slots()[0]).ball, "Ben kept a ball of his own")
	Net.transport.cut = false
	Net.transport.present = [] as Array[int]
	Net.follow_for = usual[0]
	Net.wait_for_rejoin = usual[1]
	await _join(port)
	_check(_world.nation == 3, "Ben came back and has nation %d, not 3" % _world.nation)
	_say("b_back")
	await _hear("m_handed_over")
	await _until(func() -> bool: return Net.others().size() == 2, "not everyone followed to Ada")
	_check(Net.role == Net.Role.GUEST, "Ben isn't a guest of Ada's")
	_say("b_followed")
	await _hear("ada_gone")
	_say("b_still_there", _world.editor_stations.serialize())
	_say("b_ruins", _ruins())
	# What Ada held moves by itself on each side until there is another holder, who tells every place now and then.
	await get_tree().create_timer(1.0 + Vehicles.PLACES_EVERY + 1.0).timeout
	_say("b_vehicles", _vehicles())
	await _hear("m_left")
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "Maker left and Ben isn't the host")
	_check(_has_ball(4), "Ben hosts without the ball")
	_same_nations("Ben")
	_world.set_time_of_day(0.3)
	_say("b_hosts")
	await _hear("m_back", 90.0)
	_check(_has_ball(5), "Ben doesn't host the recovered world")
	Net.remove_player(Net.others()[0])   # not an admin: nothing happens
	await get_tree().create_timer(1.0).timeout
	_say("b_tried")
	_check((await _until_put_out()).begins_with("Maker removed"), "Ben wasn't told who removed him")
	var slot := SaveSystem.list_slots()[0]
	_check(not SaveSystem.share_of(slot).ball and SaveSystem.recover(slot.slot, "Ben") != OK and SaveSystem.latest_slot().is_empty(), "Ben could go on with his copy")
	await get_tree().create_timer(1.0).timeout
	await _join(port)
	_say("b_again")
	var why: String = await _until_put_out()
	_check(why.begins_with("The host removed"), "Ben wasn't told why, but \"%s\"" % why)
	_check((await _join(port, "nope")).begins_with("The host removed"), "Ben could come back after being removed")
	_say("b_out")
