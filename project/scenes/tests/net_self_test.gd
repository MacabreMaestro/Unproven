extends Node
## Automated multiplayer check (run by tools/run_tests.ps1):
##   godot --headless --path project res://scenes/tests/net_self_test.tscn -- --default-settings
## Hosts a world and starts two more copies of the game that join it on this computer. Together they
## build, walk, hand the world over, and lose their host without warning. Steps are kept in order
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
	Settings.set_value("multiplayer", "name", {"m": "Maker", "a": "Ada", "b": "Ben"}[_who], false)
	Settings.set_value("multiplayer", "port", own_port, false)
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


func _join(port: int) -> void:
	Net.join("127.0.0.1", port)
	var problem: String = await Net.join_ended
	_check(problem.is_empty(), "joining failed: " + problem)
	if problem.is_empty():
		Game._session = {"shared": true}
		await _open_world()


func _count(blocks: int, when: String) -> void:
	await _until(func() -> bool: return _world.blocks.count() == blocks, "%s: not %d blocks" % [when, blocks])


## Every block's number and place.
func _blocks() -> Dictionary:
	var out := {}
	for number: int in _world.blocks.numbers():
		out[number] = _world.physics_world.get_body_place(_world.blocks.body_of(number))
	return out


func _compare_blocks(theirs: Variant, when: String) -> void:
	var ours := _blocks()
	if not theirs is Dictionary or theirs.size() != ours.size():
		_check(false, "%s: the others have other blocks" % when)
		return
	for number: int in ours:
		if not theirs.has(number):
			_check(false, "%s: a block has another number elsewhere" % when)
		elif SharedWorld._distance(ours[number], theirs[number]) > 0.05:
			_check(false, "%s: a block is %.2f m away from where it is elsewhere" % [when, SharedWorld._distance(ours[number], theirs[number])])


func _place(kind: int, away: Vector3) -> int:
	var physics: UnpPhysicsWorld = _world.physics_world
	var at := physics.move_over_ground(physics.put_on_ground(physics.move_over_ground(_world.player.feet_position(), Vector3(away.x, 0, away.z)), 0.0), Vector3.UP * away.y)
	var body: int = _world.blocks.place(kind, at, Quaternion(physics.get_upright(at)))
	return _world.blocks.number_of(body)


func _sent_bytes() -> int:
	return int((multiplayer.multiplayer_peer as ENetMultiplayerPeer).host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA))


# ------------------------------------------------------------------ the three

func _run_maker(port: int) -> void:
	await _open_world()
	_world.weather.start_calm()
	var problem: String = _world.shared.open()
	if not problem.is_empty():
		_check(false, problem)
		return
	for who in ["a", "b"]:
		_pids[who] = OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"res://scenes/tests/net_self_test.tscn", "--", "--default-settings", "--role=" + who, "--port=%d" % port,
			"--own-port=%d" % (port + (1 if who == "a" else 2))])
	if await _until(func() -> bool: return Net.others().size() == 2, "the others didn't join", 90.0):
		await _test_together()
	for who: String in _pids:
		if OS.is_process_running(_pids[who]):
			OS.kill(_pids[who])


func _test_together() -> void:
	# Building: what one places is there for all, in the same spot, once it has come to rest.
	_place(1, Vector3(3, 0.6, 0))
	_say("m_built")
	await _hear("a_built")
	await _count(2, "after Ada built")
	await get_tree().create_timer(4.0).timeout
	_say("settled")
	_compare_blocks(await _hear("a_blocks"), "after Ada built")
	_compare_blocks(await _hear("b_blocks"), "after Ada built")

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

	# Removing, time and weather.
	_world.weather.choose(false, {"storms": 0.0, "intensity": 0.2, "clouds": 0.7, "wind": 0.1}, true)
	_world.set_time_of_day(0.8)
	_say("remove")
	await _count(1, "after Ben removed one")
	var ben: Variant = await _hear("b_removed")
	_check(absf(ben.time - _world.time_of_day) * _world.config.cycle_minutes * 60.0 < 6.0, "Ben's clock is off (%.3f, %.3f)" % [ben.time, _world.time_of_day])
	_check(absf(ben.clouds - 0.7) < 0.01, "Ben has other weather settings")

	# Two menus open don't stop the world.
	Game.toggle_pause()
	_check(not get_tree().paused, "a menu stopped the shared world")
	Game.toggle_pause()

	# Handing over, as planned.
	_check(await Net.hand_over(there.member), "handing over to Ada failed")
	_check(Net.role == Net.Role.GUEST and Net.host_member == there.member, "Ada isn't the host")
	await _until(func() -> bool: return Net.others().size() == 2, "not everyone followed to Ada")
	_place(0, Vector3(0, 0.6, 3))
	_say("m_built_again")
	_check(not _world.save_game(), "a guest could save the world")
	_check(await _hear("a_hosts") == true, "Ada didn't take over")
	await _hear("b_followed")

	# The host is gone without a word.
	OS.kill(_pids["a"])
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "nobody took over from Ada")
	await _until(func() -> bool: return Net.others().size() == 1, "Ben didn't come along")
	_say("ada_gone")
	await _count(3, "after Ben built with the new host")
	_compare_blocks(await _hear("b_built"), "after Ada was gone")

	# Leaving: the world goes to Ben.
	await Net.leave()
	_check(Net.role == Net.Role.ALONE and _world.blocks.count() == 3, "leaving didn't leave the world as it was")
	_say("m_left")
	await _hear("b_hosts")
	await _until(func() -> bool: return not OS.is_process_running(_pids["b"]), "Ben didn't come to an end")
	_check(OS.get_process_exit_code(_pids["b"]) == 0, "Ben had failures")
	for file in DirAccess.get_files_at(FOLDER):
		if file.begins_with("failed_") and not file.begins_with("failed_m"):
			_failures.append("%s: %s" % [file, FileAccess.open(FOLDER.path_join(file), FileAccess.READ).get_var()])
	for file in DirAccess.get_files_at(FOLDER):
		DirAccess.remove_absolute(FOLDER.path_join(file))
	DirAccess.remove_absolute(FOLDER)


func _run_ada(port: int) -> void:
	await _join(port)
	await _hear("m_built", 90.0)
	await _count(1, "after Maker built")
	_place(0, Vector3(-3, 2.5, 0))   # it falls
	_say("a_built")
	await _hear("settled")
	_say("a_blocks", _blocks())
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
	await _hear("m_built_again")
	await _count(2, "with Ada as the host")
	_check(not _world.slot.is_empty(), "the new host didn't save the world")
	for slot in SaveSystem.list_slots():   # she won't get to do it later
		SaveSystem.delete_slot(slot.slot)
	DirAccess.remove_absolute(SaveSystem.root)
	_say("a_hosts", _failures.is_empty())
	await get_tree().create_timer(60.0).timeout   # ended by Maker


func _run_ben(port: int) -> void:
	await _join(port)
	await _hear("a_built", 90.0)
	await _count(2, "after Ada built")
	await _hear("settled")
	_say("b_blocks", _blocks())
	await _hear("remove")
	await _count(2, "before Ben removes one")
	var stone := -1
	for number: int in _world.blocks.numbers():
		if _world.blocks.type_index_of(_world.blocks.body_of(number)) == 1:
			stone = number
	_world.blocks.remove(_world.blocks.body_of(stone))
	await get_tree().create_timer(1.0).timeout
	_say("b_removed", {"time": _world.time_of_day, "clouds": _world.weather.choices.clouds})
	await _hear("m_built_again")
	await _count(2, "after the change of host")
	_check(Net.role == Net.Role.GUEST, "Ben isn't a guest of Ada's")
	_say("b_followed")
	await _hear("ada_gone")
	_place(2, Vector3(0, 0.6, -3))
	await get_tree().create_timer(2.0).timeout
	_say("b_built", _blocks())
	await _hear("m_left")
	await _until(func() -> bool: return Net.role == Net.Role.HOST, "Maker left and Ben isn't the host")
	_check(_world.blocks.count() == 3, "Ben has %d blocks in the end" % _world.blocks.count())
	_say("b_hosts")
