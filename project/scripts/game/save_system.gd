class_name SaveSystem
extends RefCounted
## World saves: one folder per world under `root` (user://saves/<slot>/):
##   meta.json   name, mode, size, seed, created / last played, play time (Load page reads only this)
##   world.json  { format, config (WorldConfig), state (player, vehicle editors, weather, time, ...; positions in world metres),
##               share (WorldShare: {} unless it was opened to others) }
##   map.bin/png the world map the 3D world is built from (MapFile)
##   turns/<turn>-<token>/  world.json as that turn of a shared world ended (WorldShare)
##   autosaves/<id>/  meta.json { saved, reason, play_time } + world.json, newest few only
## Autosaves never touch the world's own save; loading one continues the same world from there.
## World names are unique: saving a new world under a taken name replaces that world, so the
## New World page asks first. Bump FORMAT_VERSION when a save can't be read by older code.

const FORMAT_VERSION := 7

## Folder holding the slots. Tests point this at a scratch folder.
static var root := "user://saves"


static func slot_dir(slot: String) -> String:
	return root.path_join(slot)


## What a world knows about being shared; {} if it never was.
static func share_of(meta: Dictionary) -> Dictionary:
	var share: Variant = meta.get("share")
	return WorldShare.read(share, share) if share is Dictionary else {}


## The slot with this computer's copy of a shared world, or "".
static func find_share(id: String) -> String:
	for meta in list_slots():
		if is_playable(meta) and share_of(meta).get("id") == id:
			return meta.slot
	return ""


## Every save, most recently played first. Each entry is its meta plus "slot".
static func list_slots() -> Array[Dictionary]:
	return Storage.list_folders(root, "slot", "last_played")


## False for worlds saved by an incompatible version (listed, so they can be deleted).
static func is_playable(meta: Dictionary) -> bool:
	return int(meta.get("format", 0)) == FORMAT_VERSION


## Slot of the most recently played world that can simply be played on, or "".
static func latest_slot() -> String:
	for meta in list_slots():
		var share := share_of(meta)
		if is_playable(meta) and (share.is_empty() or (share.ball and not share.unsure)):
			return meta.slot
	return ""


## The slot of the world with this name, or "".
static func find_slot(world_name: String) -> String:
	for meta in list_slots():
		if Storage.same_name(str(meta.get("name", "")), world_name):
			return meta.slot
	return ""


## `world_name`, or with the first number behind it that makes it new.
static func free_name(world_name: String) -> String:
	var out := Storage.clean_name(world_name)
	var n := 2
	while not find_slot(out).is_empty():
		out = "%s (%d)" % [Storage.clean_name(world_name).left(42), n]
		n += 1
	return out


## "World 1", or the first number no world uses yet.
static func unused_name() -> String:
	var n := 1
	while not find_slot("World %d" % n).is_empty():
		n += 1
	return "World %d" % n


## Saves a new world. A world that already has this name is replaced, but only once the new one
## is safely written. Returns the new slot, or "" on failure.
static func create_world(config: Dictionary, map: UnpWorldMap) -> String:
	var replaced := find_slot(str(config.name))
	var slot := create_slot(str(config.name))
	if slot.is_empty():
		return ""
	var err := MapFile.save(slot_dir(slot), map)
	if err == OK:
		err = save_world(slot, config, {})
	if err != OK:
		push_error("Creating world '%s' failed: %s" % [config.name, error_string(err)])
		delete_slot(slot)
		return ""
	if not replaced.is_empty():
		delete_slot(replaced)
	return slot


## Makes a new, empty slot folder named after the world. Returns its id, or "" on failure.
static func create_slot(world_name: String) -> String:
	return Storage.create_folder(root, world_name, "world")


## Not while a server on this computer runs it.
static func delete_slot(slot: String) -> Error:
	if not slot.is_empty() and DedicatedServer.running_slot() == slot:
		return ERR_BUSY
	return Storage.delete_folder(slot_dir(slot)) if not slot.is_empty() else ERR_DOES_NOT_EXIST


## Deletes a world that was made just now and never entered. Not to the recycle bin: there is nothing in it.
static func discard_new(slot: String) -> void:
	if not slot.is_empty() and (load_world(slot).get("state", {}) as Dictionary).is_empty():
		Storage.delete_folder(slot_dir(slot), true)


## Whether a save is only a guest's copy that nobody will ever need: of a server that ends with its
## host, which sends everything again to whoever joins. Copies of persistent servers stay (the world
## may go on from here), and so does anything that holds an earlier state or autosaves.
static func is_spare(meta: Dictionary) -> bool:
	var share := share_of(meta)
	return is_playable(meta) and not share.is_empty() and not (share.ball or share.unsure or share.admin or share.persistent) \
			and list_turns(meta.slot).is_empty() and list_autosaves(meta.slot).is_empty()


## Deletes the save if it is_spare().
static func drop_spare(slot: String) -> void:
	var meta := read_meta(slot) if not slot.is_empty() else {}
	meta["slot"] = slot
	if is_spare(meta) and DedicatedServer.running_slot() != slot:
		Storage.delete_folder(slot_dir(slot), true)


## When the game starts: what crashes and lost connections have left. A copy played within the last
## day may be in use by another window of the game.
static func tidy() -> void:
	Storage.tidy(root)
	for meta in list_slots():
		if Storage.now() - float(meta.get("last_played", 0.0)) > 86400.0:
			drop_spare(meta.slot)


## Fails if the name is empty or another world has it.
static func rename_slot(slot: String, new_name: String) -> Error:
	var title := Storage.clean_name(new_name)
	if title.is_empty():
		return ERR_INVALID_PARAMETER
	var owner := find_slot(title)
	if not owner.is_empty() and owner != slot:
		return ERR_ALREADY_EXISTS
	var meta := read_meta(slot)
	if meta.is_empty():
		return ERR_DOES_NOT_EXIST
	# The world carries its name too, or the next save would bring the old one back.
	var path := slot_dir(slot).path_join("world.json")
	var data := Storage.read_json(path)
	if data.get("config") is Dictionary:
		data.config["name"] = title
		var err := Storage.write_json(path, data)
		if err != OK:
			return err
	meta["name"] = title
	return Storage.write_json(slot_dir(slot).path_join("meta.json"), meta)


static func read_meta(slot: String) -> Dictionary:
	return Storage.read_json(slot_dir(slot).path_join("meta.json"))


## Writes world.json ({config, state, share}) and refreshes meta.json from it.
static func save_world(slot: String, config: Dictionary, state: Dictionary, share := {}) -> Error:
	if slot.is_empty() or not DirAccess.dir_exists_absolute(slot_dir(slot)):
		return ERR_FILE_NOT_FOUND
	var err := Storage.write_json(slot_dir(slot).path_join("world.json"),
		{"format": FORMAT_VERSION, "config": config, "state": state, "share": share})
	if err != OK:
		return err
	var meta := read_meta(slot)
	meta.merge({
		"format": FORMAT_VERSION,
		"name": str(config.get("name", "")),
		"kind": str(WorldConfig.sanitize(config).kind),
		"size_km": float(config.get("size_km", 0.0)),
		"seed": int(config.get("seed", 0)),
		"cycle_minutes": float(config.get("cycle_minutes", 0.0)),
		"play_time": float(state.get("play_time", 0.0)),
		"last_played": Storage.now(),
		"share": share,
	}, true)
	if not meta.has("created"):
		meta["created"] = meta.last_played
	# A shared world that goes on on another computer: its autosaves here are of a world that has
	# moved on since. They could never be opened (WorldShare.why_not) and are only in the way.
	if share.get("ball") == false:
		Storage.delete_folder(autosave_dir(slot), true)
	return Storage.write_json(slot_dir(slot).path_join("meta.json"), meta)


## { format, config, state, share }, or {} if the slot is missing, unreadable or from an incompatible version.
## With `autosave`, the state comes from that autosave instead of the save itself.
static func load_world(slot: String, autosave := "") -> Dictionary:
	var folder := slot_dir(slot) if autosave.is_empty() else autosave_dir(slot).path_join(autosave)
	var data := Storage.read_json(folder.path_join("world.json"))
	if int(data.get("format", 0)) != FORMAT_VERSION or not data.get("config") is Dictionary:
		return {}
	if not data.get("state") is Dictionary:
		data["state"] = {}
	data["share"] = share_of(read_meta(slot))   # an autosave may carry an old one
	return data


# ------------------------------------------------------------------ shared worlds

static func turns_dir(slot: String) -> String:
	return slot_dir(slot).path_join("turns")


## Keeps the state a turn of a shared world ended in, the newest few. One that is there stays.
static func write_turn(slot: String, config: Dictionary, state: Dictionary, share: Dictionary) -> Error:
	if slot.is_empty() or not DirAccess.dir_exists_absolute(slot_dir(slot)):
		return ERR_FILE_NOT_FOUND
	var folder := turns_dir(slot).path_join("%d-%s" % [share.turn, share.token])
	if FileAccess.file_exists(folder.path_join("world.json")):
		return OK
	var err := DirAccess.make_dir_recursive_absolute(folder)
	if err == OK:
		err = Storage.write_json(folder.path_join("world.json"), {"format": FORMAT_VERSION, "config": config, "state": state})
	if err != OK:
		return err
	var names := Array(DirAccess.get_directories_at(turns_dir(slot)))
	names.sort_custom(func(a: String, b: String) -> bool: return int(a.get_slice("-", 0)) > int(b.get_slice("-", 0)))
	for old: String in names.slice(WorldShare.REMEMBERED + 2):
		Storage.delete_folder(turns_dir(slot).path_join(old), true)
	return OK


## Tokens of the turns kept here.
static func list_turns(slot: String) -> Array[String]:
	var out: Array[String] = []
	if not slot.is_empty() and DirAccess.dir_exists_absolute(turns_dir(slot)):
		for folder in DirAccess.get_directories_at(turns_dir(slot)):
			out.append(folder.get_slice("-", 1))
	return out


## The state of a turn, or {}.
static func load_turn(slot: String, token: String) -> Dictionary:
	if not slot.is_empty() and DirAccess.dir_exists_absolute(turns_dir(slot)):
		for folder in DirAccess.get_directories_at(turns_dir(slot)):
			if folder.get_slice("-", 1) == token:
				var data := Storage.read_json(turns_dir(slot).path_join(folder).path_join("world.json"))
				if int(data.get("format", 0)) == FORMAT_VERSION and data.get("state") is Dictionary:
					return data.state
	return {}


## An admin goes on with the copy that is here: the ball is here from now on.
static func recover(slot: String, player: String) -> Error:
	var data := load_world(slot)
	if data.is_empty() or data.share.is_empty() or not data.share.admin:
		return ERR_UNAUTHORIZED
	var err := write_turn(slot, data.config, data.state, data.share)
	if err != OK:
		return err
	return save_world(slot, data.config, data.state, WorldShare.take(data.share, player, float(data.state.get("play_time", 0.0))))


# ------------------------------------------------------------------ autosaves

static func autosave_dir(slot: String) -> String:
	return slot_dir(slot).path_join("autosaves")


## Every autosave of a world, newest first: { id, saved, reason, play_time }.
static func list_autosaves(slot: String) -> Array[Dictionary]:
	return Storage.list_folders(autosave_dir(slot), "id", "saved")


## Adds an autosave and deletes the oldest ones beyond `keep`.
static func write_autosave(slot: String, config: Dictionary, state: Dictionary, reason: String, keep: int) -> Error:
	if slot.is_empty() or not DirAccess.dir_exists_absolute(slot_dir(slot)):
		return ERR_FILE_NOT_FOUND
	var id := Storage.create_folder(autosave_dir(slot), "autosave", "autosave")
	if id.is_empty():
		return ERR_CANT_CREATE
	var folder := autosave_dir(slot).path_join(id)
	var err := Storage.write_json(folder.path_join("world.json"), {"format": FORMAT_VERSION, "config": config, "state": state})
	if err == OK:   # last, so an unfinished autosave is never listed
		err = Storage.write_json(folder.path_join("meta.json"),
			{"saved": Storage.now(), "reason": reason, "play_time": float(state.get("play_time", 0.0))})
	if err != OK:
		Storage.delete_folder(folder, true)
		return err
	for old in list_autosaves(slot).slice(maxi(1, keep)):
		Storage.delete_folder(autosave_dir(slot).path_join(old.id), true)
	return OK


static func delete_autosave(slot: String, id: String) -> Error:
	return Storage.delete_folder(autosave_dir(slot).path_join(id)) if not id.is_empty() else ERR_DOES_NOT_EXIST


## Marks the slot as just played (Continue picks the most recent).
static func touch(slot: String) -> void:
	var meta := read_meta(slot)
	if not meta.is_empty():
		meta["last_played"] = Storage.now()
		Storage.write_json(slot_dir(slot).path_join("meta.json"), meta)
