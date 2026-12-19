extends Node
## Automated multiplayer check (run by tools/run_tests.ps1):
##   godot --headless --path project res://scenes/tests/net_self_test.tscn -- --default-settings
## Hosts a world and starts two more copies of the game that join it on this computer, through
## LocalTransport instead of Steam (steam_check.tscn tries that). Together they walk, change the weather, hand the world over, and lose their host without warning. Steps are kept in order
## with small files in user://test_net. Prints "NET SELF TEST PASS" and exits 0, or lists failures.

const FOLDER := "user://test_net"
const PATIENCE := 45.0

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
	if _who == "m":
		for file in DirAccess.get_files_at(FOLDER) if DirAccess.dir_exists_absolute(FOLDER) else PackedStringArray():
			DirAccess.remove_absolute(FOLDER.path_join(file))
		DirAccess.make_dir_recursive_absolute(FOLDER)
		own_port = randi_range(20000, 45000)
	Net.transport = LocalTransport.new(own_port, {"m": "Maker", "a": "Ada", "b": "Ben"}[_who])
	match _who:
		"m": await _run_maker(own_port)
		"a": await _run_ada(port)
		"b": await _run_ben(port)
	for slot in SaveSystem.list_slots():
		SaveSystem.delete_slot(slot.slot)
	DirAccess.remove_absolute(SaveSystem.root)
	if _who == "m":
		print("NET SELF TEST %s" % ("PASS" if _failures.is_empty() else "FAIL\n  - " + "\n  - ".join(_failures)))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(ok: bool, text: String) -> void:
	if not ok:
		_failures.append("%s: %s" % [_who, text])
		_say("failed_%s_%d" % [_who, _failures.size()], text)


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
	return FileAccess.open(path, FileAccess.READ).get_var()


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


## The same world, with the same things standing in it.
func _same_world(theirs: Variant, when: String) -> void:
	_check(theirs == _world.workbenches.serialize() and _world.workbenches.count() == 1, "%s: the workbench is at %s for them, not %s" % [when, theirs, _world.workbenches.serialize()])


func _sent_bytes() -> int:
	return int((multiplayer.multiplayer_peer as ENetMultiplayerPeer).host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA))


# ------------------------------------------------------------------ the three

func _run_maker(port: int) -> void:
	await _open_world()
	_world.weather.start_calm()
	var problem: String = await Net.host({"most": 3, "password": "storm"})
	if not problem.is_empty():
		_check(false, problem)
		return
	for who in ["a", "b"]:
		_pids[who] = OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"res://scenes/tests/net_self_test.tscn", "--", "--default-settings", "--role=" + who, "--port=%d" % port,
			"--own-port=%d" % (port + (1 if who == "a" else 2))])
	if await _until(func() -> bool: return Net.others().size() == 2, "the others didn't join", 90.0):
		await _test_together(port)
	for who: String in _pids:
		if OS.is_process_running(_pids[who]):
			OS.kill(_pids[who])


func _test_together(port: int) -> void:
	_same_world(await _hear("a_there", 90.0), "Ada")
	_same_world(await _hear("b_there", 90.0), "Ben")

	# Walking.
	_sent_bytes()
	var started := Time.get_ticks_msec()
	_say("walk")
	var there: Variant = await _hear("a_walked")
	print("host sent %.1f kB/s to two players while one walked" % (_sent_bytes() / 1.024 / (Time.get_ticks_msec() - started)))
	await get_tree().create_timer(0.5).timeout
	var ada: OtherPlayer = _world.shared.get_other(there.member)
	var place: Array = there.place
	_check(ada != null and Vector3(ada.place[0] - place[0], ada.place[1] - place[1], ada.place[2] - place[2]).length() < 0.2,
		"Ada is seen somewhere else than she is")
	_check(there.moved > 1.5, "Ada didn't get anywhere (%.1f m)" % there.moved)

	# Time and weather.
	_world.weather.choose({"cloud": 0.7, "rain": 0.0, "fog": 0.6}, true)
	_world.set_time_of_day(0.8)
	_say("weather")
	var ben: Variant = await _hear("b_weather")
	_check(absf(ben.time - _world.time_of_day) * _world.config.cycle_minutes * 60.0 < 6.0, "Ben's clock is off (%.3f, %.3f)" % [ben.time, _world.time_of_day])
	_check(absf(ben.cloud - 0.7) < 0.02 and absf(ben.fog - 0.6) < 0.02, "Ben doesn't see the weather Maker set (%s)" % ben)
	_check(ben.own == 0, "Ben took Maker's weather for his own")

	# Two menus open don't stop the world.
	Game.toggle_pause()
	_check(not get_tree().paused, "a menu stopped the shared world")
	Game.toggle_pause()

	# Handing over, as planned.
	_check(await Net.hand_over(there.member), "handing over to Ada failed")
	_check(Net.role == Net.Role.GUEST and Net.host_member == there.member, "Ada isn't the host")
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

	# Leaving: the world goes to Ben.
	await Net.leave()
	_check(Net.role == Net.Role.ALONE and _world.workbenches.count() == 1, "leaving didn't leave the world as it was")
	_say("m_left")
	await _hear("b_hosts")
	_world.queue_free()
	await get_tree().process_frame
	await _join(port + 2)
	_check(Net.role == Net.Role.GUEST and _world.player.feet_position().is_finite(), "Maker isn't Ben's guest")
	var reason := [""]
	Net.put_out.disconnect(_world._back_to_menu)
	Net.put_out.connect(func(why: String) -> void: reason[0] = why)
	_say("m_back")
	await _until(func() -> bool: return Net.role == Net.Role.ALONE, "Maker wasn't removed")
	_check(reason[0].begins_with("The host removed"), "Maker wasn't told why: '%s'" % reason[0])
	_check((await _join(port + 2, "nope")).begins_with("The host removed"), "Maker could come back after being removed")
	_say("m_out")
	await _until(func() -> bool: return not OS.is_process_running(_pids["b"]), "Ben didn't come to an end")
	_check(OS.get_process_exit_code(_pids["b"]) == 0, "Ben had failures")
	for file in DirAccess.get_files_at(FOLDER):
		if file.begins_with("failed_") and not file.begins_with("failed_m"):
			_failures.append("%s: %s" % [file, FileAccess.open(FOLDER.path_join(file), FileAccess.READ).get_var()])
	for file in DirAccess.get_files_at(FOLDER):
		DirAccess.remove_absolute(FOLDER.path_join(file))
	DirAccess.remove_absolute(FOLDER)


func _run_ada(port: int) -> void:
	_check(await _join(port, "wrong") == "The password is wrong.", "a wrong password was let in")
	var how := [""]
	Net.join_progress.connect(func(text: String, _part: float) -> void: how[0] = text)
	await _join(port)
	_check(how[0].begins_with("Creating"), "the map was sent instead of made from the seed")
	_say("a_there", _world.workbenches.serialize())
	await _hear("walk")
	var physics: UnpPhysicsWorld = _world.physics_world
	var before: Vector3 = _world.player.feet_position()
	Input.action_press(&"move_back")
	await get_tree().create_timer(1.5).timeout
	Input.action_release(&"move_back")
	await get_tree().create_timer(0.7).timeout
	_say("a_walked", {"member": Net.member, "place": Array(physics.to_world(_world.player.feet_position())), "moved": before.distance_to(_world.player.feet_position())})
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "Ada was never made host", 90.0)
	await _until(func() -> bool: return Net.others().size() == 2, "not everyone came to Ada")
	await _hear("m_handed_over")
	_check(not _world.slot.is_empty(), "the new host didn't save the world")
	for slot in SaveSystem.list_slots():   # she won't get to do it later
		SaveSystem.delete_slot(slot.slot)
	DirAccess.remove_absolute(SaveSystem.root)
	_say("a_hosts", _failures.is_empty())
	await get_tree().create_timer(60.0).timeout   # ended by Maker


func _run_ben(port: int) -> void:
	await _join(port)
	_say("b_there", _world.workbenches.serialize())
	await _hear("weather", 90.0)
	await get_tree().create_timer(1.0).timeout
	_say("b_weather", {"time": _world.time_of_day, "cloud": _world.weather.here.cloud, "fog": _world.weather.here.fog, "own": _world.weather.choices.size()})
	await _hear("m_handed_over")
	await _until(func() -> bool: return Net.others().size() == 2, "not everyone followed to Ada")
	_check(Net.role == Net.Role.GUEST, "Ben isn't a guest of Ada's")
	_say("b_followed")
	await _hear("ada_gone")
	_say("b_still_there", _world.workbenches.serialize())
	await _hear("m_left")
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "Maker left and Ben isn't the host")
	_say("b_hosts")
	# Maker, who had hosted, comes back as a guest with a drawn map, and is removed.
	await _until(func() -> bool: return Net.roster.size() == 2, "Maker didn't come back")
	await _hear("m_back")
	Net.remove_player(Net.others()[0])
	await _until(func() -> bool: return Net.others().is_empty(), "Maker couldn't be removed")
	await _hear("m_out")
