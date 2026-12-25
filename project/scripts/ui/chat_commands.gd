class_name ChatCommands
extends RefCounted
## The commands typed in the chat: a line beginning with "/" is one, never a message. Each has a name,
## short forms, what it takes, a line about it for /help and more for /help <command>, and what it
## does. Adding one with add() is all it takes: /help lists it, the list under the chat suggests it.
##
##   commands.add("clear", ["cl"], "", "Clears this tab.", "…", func(args: PackedStringArray) -> void: …)

class Command:
	var name := ""
	var short: PackedStringArray = []
	var takes := ""                 # what follows the name, as shown: "<command>", "<message>"
	var summary := ""               # one line, for the list
	var details := ""               # more, for /help <name>
	var run := Callable()           # (args: PackedStringArray) -> void
	var allowed := Callable()       # () -> bool: whether this player may use it now; none: anyone
	var completes := Callable()     # (typed: String) -> PackedStringArray: what its first word may be

	func usage() -> String:
		return "/" + name + ("" if takes.is_empty() else " " + takes)

	func names() -> String:
		var all := "/" + name
		for one in short:
			all += ", /" + one
		return all

	func may() -> bool:
		return not allowed.is_valid() or bool(allowed.call())


const MOST_SUGGESTED := 8

var _list: Array[Command] = []


func add(name: String, short: PackedStringArray, takes: String, summary: String, details: String, run: Callable) -> Command:
	var command := Command.new()
	command.name = name
	command.short = short
	command.takes = takes
	command.summary = summary
	command.details = details
	command.run = run
	_list.append(command)
	return command


func all() -> Array[Command]:
	return _list.filter(func(command: Command) -> bool: return command.may())


## The command a word names (its name or a short form, any case, with or without "/"), or null.
func find(word: String) -> Command:
	var wanted := word.trim_prefix("/").to_lower()
	for command in all():
		if command.name == wanted or command.short.has(wanted):
			return command
	return null


static func is_command(line: String) -> bool:
	return line.strip_edges().begins_with("/")


## [command word, arguments] of a line ("/help clear" -> ["help", ["clear"]]).
static func split(line: String) -> Array:
	var words := line.strip_edges().trim_prefix("/").split(" ", false)
	if words.is_empty():
		return ["", PackedStringArray()]
	return [words[0], words.slice(1)]


## Runs a line. "" if it ran, else what is wrong.
func run(line: String) -> String:
	var parts := split(line)
	if str(parts[0]).is_empty():
		return "Type a command after the /. /help lists them."
	var command := find(parts[0])
	if command == null:
		return "There is no command /%s. /help lists them." % parts[0]
	command.run.call(parts[1])
	return ""


## What to suggest under a line being typed: [text to put in the line, what it shows] pairs. The
## first word: commands it begins (/help first, then the others in order); after it, what that
## command's first word may be.
func suggestions(line: String) -> Array[Array]:
	var out: Array[Array] = []
	if not is_command(line):
		return out
	var typed := line.strip_edges(true, false).trim_prefix("/")
	var space := typed.find(" ")
	if space < 0:   # still the command's name
		var word := typed.to_lower()
		for command in all():
			var matches := command.name.begins_with(word) or Array(command.short).any(func(s: String) -> bool: return s.begins_with(word))
			if matches and out.size() < MOST_SUGGESTED:
				out.append(["/" + command.name + " ", "%s   %s" % [command.usage(), command.summary]])
		return out
	var command := find(typed.left(space))
	if command == null or not command.completes.is_valid():
		return out
	var rest := typed.substr(space + 1).strip_edges(true, false)
	if rest.contains(" "):
		return out
	for word: String in command.completes.call(rest.to_lower()):
		if out.size() < MOST_SUGGESTED:
			out.append(["/" + command.name + " " + word, "/%s %s" % [command.name, word]])
	return out


## The list /help gives, a line per command.
func help_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	for command in all():
		var short := "" if command.short.is_empty() else "  (/" + ", /".join(command.short) + ")"
		lines.append("%s%s: %s" % [command.usage(), short, command.summary])
	return lines


## What /help <word> says.
func help_about(word: String) -> String:
	var command := find(word)
	if command == null:
		return "There is no command /%s. /help lists them." % word.trim_prefix("/")
	var text := "%s: %s" % [command.usage(), command.summary]
	if not command.details.is_empty():
		text += " " + command.details
	if not command.short.is_empty():
		text += " Also: " + command.names().substr(command.name.length() + 3) + "."
	return text


## Names of the commands that begin with `typed` (for /help's word).
func names_beginning(typed: String) -> PackedStringArray:
	var out := PackedStringArray()
	for command in all():
		if command.name.begins_with(typed):
			out.append(command.name)
	return out
