class_name WorldShare
extends RefCounted
## What a world that was opened to others knows about that: a Dictionary saved with it on the
## computer of everyone who played there.
##
## There is only one such world, however many computers keep a copy of it. Its present state is
## where "the ball" is: with whoever hosts it, or hosted it last. Only that copy can be opened; all
## others wait for the world to run again and are brought up to date when their player joins. Each
## time the ball goes to another player a new turn begins. The last turns are remembered with the
## state they ended in (SaveSystem snapshots), so that an admin can go back to one, or go on with
## their own copy if whoever has the ball never comes back.
##
##   id          tells worlds apart, whatever they are called
##   name        of the server
##   persistent  goes on with another player when the one who opened it leaves
##   moves       goes to the computer that runs it best by itself
##   owner       who opened it first; admins: who may go back, remove players, close it (Net.key_of)
##   turn, token number of this turn, and a random name for it: after a mishap two may have one number
##   holder      name of who has the ball
##   history     earlier turns, newest first: {turn, token, name, until, play_time}
##   global_chat the Global tab of the chat can be used
##   overhead    names and Local chat show over players' heads (else only the name of who is looked at)
## And only about this computer's copy, never sent:
##   ball        this copy is the world
##   unsure      others were there when contact was lost: perhaps they went on
##   admin       the player here is an admin

const REMEMBERED := 10
const LOCAL: Array[String] = ["ball", "unsure", "admin"]


## For a world that is opened to others for the first time.
static func create(title: String, key: String, player: String) -> Dictionary:
	return {"id": _random(), "name": title, "persistent": false, "moves": true, "global_chat": true, "overhead": true, "owner": key, "admins": [key],
		"turn": 1, "token": _random().left(8), "holder": player, "history": [], "ball": true, "unsure": false, "admin": true}


static func _random() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


## The next turn, with the ball here. `play_time` is how far the world had got.
static func take(share: Dictionary, player: String, play_time: float) -> Dictionary:
	var out := share.duplicate(true)
	remember(out, entry_of(share, play_time))
	out.turn = int(share.turn) + 1
	out.token = _random().left(8)
	out.holder = player
	out.ball = true
	out.unsure = false
	return out


## The line of the present turn in the history.
static func entry_of(share: Dictionary, play_time: float) -> Dictionary:
	return {"turn": share.turn, "token": share.token, "name": share.holder, "until": Storage.now(), "play_time": play_time}


## Adds a turn to the history, unless it is there.
static func remember(share: Dictionary, entry: Dictionary) -> void:
	var history: Array = share.history
	for known: Dictionary in history:
		if known.token == entry.token and known.turn == entry.turn:
			return
	history.append(entry)
	history.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.turn > b.turn if a.turn != b.turn else a.until > b.until)
	if history.size() > REMEMBERED:
		history.resize(REMEMBERED)


## Whether a copy of the same world has something the other one doesn't come from.
static func is_ahead(copy: Dictionary, of: Dictionary, play_time: float, its_play_time: float) -> bool:
	if copy.get("id") != of.get("id"):
		return false
	if int(copy.turn) != int(of.turn):
		return int(copy.turn) > int(of.turn)
	return copy.token != of.token and play_time > its_play_time


## What others may know.
static func for_others(share: Dictionary) -> Dictionary:
	var out := share.duplicate(true)
	for key in LOCAL:
		out.erase(key)
	return out


static func read_entry(said: Variant) -> Dictionary:
	if not said is Dictionary or not _is_id(said.get("token"), 8):
		return {}
	return {"turn": _whole(said.get("turn")), "token": said.token, "name": Net.clean_name(str(said.get("name", ""))),
		"until": _number(said.get("until")), "play_time": _number(said.get("play_time"))}


## Checks what came from another computer or a file; {} if it is none. `local` comes from here.
static func read(said: Variant, local := {}) -> Dictionary:
	if not said is Dictionary or not _is_id(said.get("id"), 32) or not _is_id(said.get("token"), 8):
		return {}
	var out := {"id": said.id, "token": said.token, "name": Net.clean_name(str(said.get("name", ""))), "persistent": said.get("persistent") == true,
		"moves": said.get("moves", true) == true, "global_chat": said.get("global_chat", true) == true, "overhead": said.get("overhead", true) == true,
		"owner": str(said.get("owner", "")).left(32), "holder": Net.clean_name(str(said.get("holder", ""))),
		"turn": clampi(_whole(said.get("turn")), 1, 1 << 40), "admins": [], "history": []}
	var admins: Variant = said.get("admins")
	if admins is Array:
		for admin: Variant in admins.slice(0, 64):
			out.admins.append(str(admin).left(32))
	var history: Variant = said.get("history")
	if history is Array:
		for entry: Variant in history.slice(0, REMEMBERED):
			var checked := read_entry(entry)
			if not checked.is_empty():
				out.history.append(checked)
	for key in LOCAL:
		out[key] = local.get(key) == true
	return out


static func _is_id(text: Variant, length: int) -> bool:
	return text is String and text.length() == length and text.is_valid_hex_number()


static func _number(value: Variant) -> float:
	return float(value) if (value is float or value is int) and is_finite(value) else 0.0


static func _whole(value: Variant) -> int:
	return int(_number(value))


# ------------------------------------------------------------------ whether a copy may be opened

## "" if the world can be opened from this copy; otherwise why it can't.
static func why_not(share: Dictionary) -> String:
	if share.is_empty() or share.ball:
		return ""
	return "%s was the last to host this world, so it goes on from their computer. Join it when they or others are playing: your copy is then brought up to date." % share.holder
