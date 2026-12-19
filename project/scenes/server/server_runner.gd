class_name ServerRunner
extends Node
## The server itself (DedicatedServer): opens the world it was told to, opens it to others, says how
## it is doing, and closes everything in order when it is asked to stop or nothing is left to host.

const SAY_EVERY := 1.0

var _words := {"state": "starting", "problem": ""}
var _say_in := 0.0
var _since := 0.0
var _stopping := false


func _ready() -> void:
	name = "ServerRunner"
	process_mode = Node.PROCESS_MODE_ALWAYS
	var config := DedicatedServer.take_config()
	var how: Dictionary = config.get("how", {}) if config.get("how") is Dictionary else {}
	_words.merge({"slot": str(config.get("slot", "")), "name": str(how.get("name", "")), "most": int(how.get("most", 2)), "version": Net.version()})
	SaveSystem.root = str(config.get("saves", SaveSystem.root))
	DedicatedServer.say(_words)
	if how.is_empty():
		_end("No settings were given.")
		return
	if not SteamService.start():
		_end(SteamService.problem)
		return
	SteamService.local_port = DedicatedServer.LOCAL_PORT
	var share := SaveSystem.share_of(SaveSystem.read_meta(_words.slot))
	if share.get("unsure", false) and share.get("moves", false):
		var elsewhere := await SteamService.look_for_servers(share.id)
		if not elsewhere.is_empty() and int(elsewhere[0].details.turn) > int(share.turn):
			_end("Players have gone on with this world while the server was away. Join them; when they leave, start the server again and go on from its copy.")
			return
	Game.play_slot(_words.slot)
	while get_tree().current_scene == null or not get_tree().current_scene.has_method(&"save_copy") or Game.is_transitioning():
		if not Game.menu_message.is_empty():
			_end(Game.menu_message)
			return
		await get_tree().process_frame
	how["dedicated"] = true
	how["persistent"] = false
	var problem: String = await Net.host(how)
	if not problem.is_empty():
		_end(problem)
		return
	Engine.max_fps = 60   # whatever the player has set for the game
	_since = Storage.now()
	_words.state = "running"
	_words.world = Net.world.title()
	print("[server] %s is open" % Net.world.share.name)


func _process(delta: float) -> void:
	_say_in -= delta
	if _say_in > 0.0:
		return
	_say_in = SAY_EVERY
	if _stopping:
		return
	if _words.state == "running":
		if Net.role == Net.Role.ALONE:   # closed by an admin
			_end("")
			return
		var own: Dictionary = Net.stats.get(Net.member, {})
		_words.merge({"since": _since, "fps": own.get("fps", 0), "work": own.get("work", 0.0), "hosting": Net.role == Net.Role.HOST,
			"players": Net.players().map(func(who: int) -> Dictionary: return {"name": Net.member_name(who), "playing": Net.roster[who].playing,
				"ping": Net.stats.get(who, {}).get("ping", 0)})}, true)
	DedicatedServer.say(_words)
	if DedicatedServer.is_asked_to_stop():
		_stop()


func _stop() -> void:
	_stopping = true
	_words.state = "stopping"
	DedicatedServer.say(_words)
	if Net.is_online():
		if Net.is_authority():
			Net.world.world.save_copy()
		await Net.leave()
	_end("")


func _end(problem: String) -> void:
	_stopping = true
	_words.state = "stopped"
	_words.problem = problem
	_words.players = []
	DedicatedServer.say(_words)
	if not problem.is_empty():
		printerr("[server] " + problem)
	get_tree().quit(0 if problem.is_empty() else 1)
