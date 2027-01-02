class_name WorldLoading
extends RefCounted
## Everything a world needs before it can open that can be worked out on another thread: its save,
## its map, the ground with its rivers and lakes, the pictures of the sky. Game runs work() on a
## worker behind the loading screen; the world scene then takes it over (Game.take_prepared()).

## What the loading screen says about each step, and how many seconds it took when it was last
## measured here. From then on the screen goes by how long it takes on this computer.
const STEPS := [
	[&"save", "Reading the world", 0.4],
	[&"nations", "Nations and their histories", 0.1],
	[&"ground", "Shaping the land, rivers and lakes", 1.0],
	[&"sky", "Clouds, stars and the moon", 1.2],
	[&"planet", "Painting the planet", 0.6],
	[&"scene", "Loading models and materials", 1.5],
	[&"opening", "Setting up the world", 0.8],
	[&"plants", "Trees, bushes and grass", 0.8],
	[&"joining", "Joining the world", 0.2],
	[&"terrain", "Building the terrain around you", 1.5],
	[&"woods", "Planting the forests", 0.5],
	[&"towns", "Raising towns and roads", 0.5],
	[&"water", "Filling rivers and lakes", 0.5],
	[&"character", "Getting your character ready", 0.5],
]

const _CloudLayer := preload("res://scenes/world/cloud_layer.gd")

# The results. `error`: why it can't be opened; everything else is missing then.
var error := ""
var slot := ""
var shared := false
var host := {}                  # Net options: open it to others once it runs
var config := {}
var share := {}                 # WorldShare: what is known about it as a shared world
var state := {}                 # {} = a new world
var map: UnpWorldMap
var surface: UnpWorldSurface
var pictures := {}              # WorldView.make_pictures(); {} when nothing is drawn
var is_new := false             # made on the New World page just now and never opened
## NationBook.make(), if the player here has to choose a nation: they have none in this world yet.
## To be read once `choice_known` is true, which is long before work() is over.
var nations: Array[Dictionary] = []
var choice_known := false
var with_start := true          # ... and where to begin: they have never been here

var _nation := 0                # the player's in this world, 0 = none yet
var _session: Dictionary
var _begin: Callable


## `session`: see Game._session. `begin` is called with the id of each step, from the worker.
func _init(session: Dictionary, begin := Callable()) -> void:
	_session = session
	_begin = begin
	slot = str(session.get("slot", ""))
	shared = bool(session.get("shared", false))
	host = session.get("host", {})
	is_new = bool(session.get("new", false))
	if shared and not Net.welcome.is_empty():   # the host sent these
		config = Net.welcome.config
		map = Net.welcome.map
		share = WorldShare.read(Net.welcome.share)
		_nation = int(Net.welcome.nation)
		with_start = not bool(Net.welcome.known)
		Net.welcome = {}


func work() -> void:
	_step(&"save")
	if shared:
		if map == null:
			error = "The connection to the host was lost."
			return
	elif slot.is_empty():
		_make_throwaway_world()
	elif DedicatedServer.running_slot() == slot:
		error = "This world is running as a server on this computer. Join it under Multiplayer → Public Servers."
		return
	else:
		var data := SaveSystem.load_world(slot, str(_session.get("autosave", "")))
		map = MapFile.load_from(SaveSystem.slot_dir(slot))
		if data.is_empty() or map == null:
			error = "This world can't be opened: its save is missing or damaged."
			return
		share = data.share
		error = WorldShare.why_not(share)
		if not error.is_empty():
			return
		config = data.config
		config.name = str(SaveSystem.read_meta(slot).get("name", config.get("name", "")))   # an autosave may carry an old name
		state = data.state
		var p: Variant = state.get("player")
		_nation = int(p.get("nation", 0)) if p is Dictionary else 0
		with_start = state.is_empty()
	config = WorldConfig.sanitize(config)
	if _nation == 0 and (shared or not slot.is_empty()) and not DedicatedServer.is_one():
		_step(&"nations")
		nations = NationBook.make(map)
	choice_known = true
	_step(&"ground")
	surface = UnpWorldSurface.new()
	surface.create(map)
	if DisplayServer.get_name() != "headless":
		_step(&"sky")
		StarCatalog.star_map()
		MoonSurface.texture()
		MaterialLibrary.prepare()
		pictures = _CloudLayer.make_pictures(map.get_seed())
		_step(&"planet")
		pictures.merge(WorldView.make_pictures(map))
	_step(&"")


func _step(id: StringName) -> void:
	if _begin.is_valid():
		_begin.call(id)


## Default world with a random seed, or the one given with `-- --seed=N` (to see a test again).
func _make_throwaway_world() -> void:
	config = WorldConfig.create()
	config.name = SaveSystem.unused_name()
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			config.seed = arg.trim_prefix("--seed=").to_int()
	map = UnpWorldMap.new()
	map.generate(WorldConfig.map_settings(config))
	config.spawn_km = WorldConfig.start_to_array(WorldConfig.default_start(map))
