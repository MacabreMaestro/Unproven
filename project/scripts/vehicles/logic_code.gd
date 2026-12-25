class_name LogicCode
extends RefCounted
## The processor language (src/core/logic/program.h) read into a tree and written back, for the tiles
## of the Logic tab (LogicGraph). Only code that compiles is read (UnpProgram says so first), so
## this reader can trust it and says nothing about mistakes.
##
## Expressions: {t: "num", text}, {t: "word", text} (pi, true, false), {t: "var", name},
## {t: "input", name} or {t: "input", number}, {t: "input_at", a} (input(expression)),
## {t: "bin", op, a, b} (+ - * / % ^ == != < <= > >= and or), {t: "un", op, a} (- not),
## {t: "call", f, args}.
## Statements, each with its first and last line: {t: "let" / "keep", name, e}, {t: "set", name,
## op ("=", "+=", ...), e}, {t: "output", name, e}, {t: "if", branches: [[condition, statements], ...],
## otherwise: statements or null}, {t: "while", cond, body}, {t: "break"}.
## Comments: {line, text} (what follows # or //, written back after #), apart from the statements.

const WORDS := ["let", "keep", "if", "else", "elif", "while", "break", "and", "or", "not", "true", "false", "pi", "output", "input"]
const PAIRS := ["==", "!=", "<=", ">=", "&&", "||", "+=", "-=", "*=", "/="]
const COMPARE := ["==", "!=", "<", "<=", ">", ">="]
## How tightly each kind of expression holds together: what is printed inside one of lower needs no
## brackets (LogicCode.text_of()).
const OR := 1
const AND := 2
const NOT := 3
const COMPARISON := 4
const SUM := 5
const PRODUCT := 6
const NEGATIVE := 7
const POWER := 8
const ATOM := 9

var statements: Array = []
var comments: Array[Dictionary] = []
var _tokens: Array[Dictionary] = []   # {kind ("num", "name", "text", "sym", "end"), text, line}
var _at := 0


## Reads code that compiles. False if it can't be read after all (then nothing is to be trusted).
func read(source: String) -> bool:
	statements = []
	comments = []
	_tokens = []
	_at = 0
	if not _read_tokens(source):
		return false
	while _peek().kind != "end":
		var one: Variant = _statement()
		if one == null:
			return false
		if one is Dictionary:
			statements.append(one)
	return true


# ------------------------------------------------------------------ tokens

func _read_tokens(s: String) -> bool:
	var line := 1
	var i := 0
	while i < s.length():
		var c := s[i]
		if c == "\n":
			line += 1
			i += 1
		elif c == " " or c == "\t" or c == "\r":
			i += 1
		elif c == "#" or (c == "/" and i + 1 < s.length() and s[i + 1] == "/"):
			var end := s.find("\n", i)
			if end < 0:
				end = s.length()
			var text := s.substr(i + (1 if c == "#" else 2), end - i - (1 if c == "#" else 2))
			comments.append({"line": line, "text": text.strip_edges(false, true)})
			i = end
		elif _is_digit(c) or (c == "." and i + 1 < s.length() and _is_digit(s[i + 1])):
			var end := i
			while end < s.length() and (_is_digit(s[end]) or s[end] == "."):
				end += 1
			if end < s.length() and (s[end] == "e" or s[end] == "E"):
				var more := end + 1
				if more < s.length() and (s[more] == "+" or s[more] == "-"):
					more += 1
				if more < s.length() and _is_digit(s[more]):
					end = more
					while end < s.length() and _is_digit(s[end]):
						end += 1
			_tokens.append({"kind": "num", "text": s.substr(i, end - i), "line": line})
			i = end
		elif _is_letter(c):
			var end := i
			while end < s.length() and (_is_letter(s[end]) or _is_digit(s[end])):
				end += 1
			_tokens.append({"kind": "name", "text": s.substr(i, end - i), "line": line})
			i = end
		elif c == "\"":
			var text := ""
			var end := i + 1
			while end < s.length() and s[end] != "\"" and s[end] != "\n":
				if s[end] == "\\" and end + 1 < s.length() and (s[end + 1] == "\"" or s[end + 1] == "\\"):
					end += 1
				text += s[end]
				end += 1
			if end >= s.length() or s[end] != "\"":
				return false
			_tokens.append({"kind": "text", "text": text, "line": line})
			i = end + 1
		else:
			var symbol := c
			if i + 1 < s.length() and s.substr(i, 2) in PAIRS:
				symbol = s.substr(i, 2)
			_tokens.append({"kind": "sym", "text": symbol, "line": line})
			i += symbol.length()
	_tokens.append({"kind": "end", "text": "", "line": line})
	return true


static func _is_digit(c: String) -> bool:
	return c >= "0" and c <= "9"


static func _is_letter(c: String) -> bool:
	return (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or c == "_"


func _peek(ahead := 0) -> Dictionary:
	return _tokens[mini(_at + ahead, _tokens.size() - 1)]


func _next() -> Dictionary:
	var token := _peek()
	if _at < _tokens.size() - 1:
		_at += 1
	return token


func _is(text: String, ahead := 0) -> bool:
	var token := _peek(ahead)
	return (token.kind == "sym" or token.kind == "name") and token.text == text


func _take(text: String) -> bool:
	if _is(text):
		_next()
		return true
	return false


func _line_before() -> int:
	return int(_tokens[maxi(_at - 1, 0)].line)


# ------------------------------------------------------------------ statements

## A statement, true for an empty one (a lone ;), null if it can't be read.
func _statement() -> Variant:
	_take(";")
	if _peek().kind == "end" or _is("}"):
		return true
	var line := int(_peek().line)
	var out: Dictionary
	if _take("let") or _is("keep"):
		var keep := _take("keep")
		var name: String = _next().text
		if not _take("="):
			return null
		var e: Variant = _expression()
		if e == null:
			return null
		out = {"t": "keep" if keep else "let", "name": name, "e": e}
	elif _take("if"):
		var branches := []
		var otherwise: Variant = null
		while true:
			var condition: Variant = _expression()
			var body: Variant = _block() if condition != null else null
			if body == null:
				return null
			branches.append([condition, body])
			if _take("elif"):
				continue
			if _is("else") and _is("if", 1):
				_next()
				_next()
				continue
			if _take("else"):
				otherwise = _block()
				if otherwise == null:
					return null
			break
		out = {"t": "if", "branches": branches, "otherwise": otherwise}
	elif _take("while"):
		var condition: Variant = _expression()
		var body: Variant = _block() if condition != null else null
		if body == null:
			return null
		out = {"t": "while", "cond": condition, "body": body}
	elif _take("break"):
		out = {"t": "break"}
	elif _take("output"):
		if not _take("("):
			return null
		var name: String = _next().text
		var e: Variant = _expression() if _take(",") else null
		if e == null or not _take(")"):
			return null
		out = {"t": "output", "name": name, "e": e}
	elif _peek().kind == "name":
		var name: String = _next().text
		var op: String = _next().text
		if not op in ["=", "+=", "-=", "*=", "/="]:
			return null
		var e: Variant = _expression()
		if e == null:
			return null
		out = {"t": "set", "name": name, "op": op, "e": e}
	else:
		return null
	out.line = line
	out.end = _line_before()
	return out


func _block() -> Variant:
	if not _take("{"):
		return null
	var body := []
	while not _is("}"):
		if _peek().kind == "end":
			return null
		var one: Variant = _statement()
		if one == null:
			return null
		if one is Dictionary:
			body.append(one)
	_next()
	return body


# ------------------------------------------------------------------ expressions

func _expression() -> Variant:
	var a: Variant = _conjunction()
	while a != null and (_take("or") or _take("||")):
		var b: Variant = _conjunction()
		a = {"t": "bin", "op": "or", "a": a, "b": b} if b != null else null
	return a


func _conjunction() -> Variant:
	var a: Variant = _negation()
	while a != null and (_take("and") or _take("&&")):
		var b: Variant = _negation()
		a = {"t": "bin", "op": "and", "a": a, "b": b} if b != null else null
	return a


func _negation() -> Variant:
	if _take("not") or _take("!"):
		var a: Variant = _negation()
		return {"t": "un", "op": "not", "a": a} if a != null else null
	return _comparison()


func _comparison() -> Variant:
	var a: Variant = _sum()
	if a != null and _peek().kind == "sym" and _peek().text in COMPARE:
		var op: String = _next().text
		var b: Variant = _sum()
		return {"t": "bin", "op": op, "a": a, "b": b} if b != null else null
	return a


func _sum() -> Variant:
	var a: Variant = _product()
	while a != null and (_is("+") or _is("-")):
		var op: String = _next().text
		var b: Variant = _product()
		a = {"t": "bin", "op": op, "a": a, "b": b} if b != null else null
	return a


func _product() -> Variant:
	var a: Variant = _unary()
	while a != null and (_is("*") or _is("/") or _is("%")):
		var op: String = _next().text
		var b: Variant = _unary()
		a = {"t": "bin", "op": op, "a": a, "b": b} if b != null else null
	return a


func _unary() -> Variant:
	if _take("-"):
		var a: Variant = _unary()
		return {"t": "un", "op": "-", "a": a} if a != null else null
	var base: Variant = _atom()
	if base != null and _take("^"):
		var power: Variant = _unary()
		return {"t": "bin", "op": "^", "a": base, "b": power} if power != null else null
	return base


func _atom() -> Variant:
	var token := _next()
	if token.kind == "num":
		return {"t": "num", "text": token.text}
	if token.kind == "sym" and token.text == "(":
		var inside: Variant = _expression()
		return inside if inside != null and _take(")") else null
	if token.kind != "name":
		return null
	if token.text in ["true", "false", "pi"]:
		return {"t": "word", "text": token.text}
	if token.text == "input":
		if not _take("("):
			return null
		var out: Variant
		if _peek().kind == "text":
			out = {"t": "input", "name": _next().text}
		elif _peek().kind == "num" and _is(")", 1):
			out = {"t": "input", "number": int(float(_next().text))}
		else:
			var a: Variant = _expression()
			out = {"t": "input_at", "a": a} if a != null else null
		return out if out != null and _take(")") else null
	if _take("("):
		var args := []
		if not _is(")"):
			while true:
				var a: Variant = _expression()
				if a == null:
					return null
				args.append(a)
				if not _take(","):
					break
		return {"t": "call", "f": token.text, "args": args} if _take(")") else null
	return {"t": "var", "name": token.text}


# ------------------------------------------------------------------ writing

## How tightly an expression holds together (OR .. ATOM).
static func strength(e: Dictionary) -> int:
	match e.t:
		"bin":
			match e.op:
				"or":
					return OR
				"and":
					return AND
				"+", "-":
					return SUM
				"*", "/", "%":
					return PRODUCT
				"^":
					return POWER
			return COMPARISON
		"un":
			return NOT if e.op == "not" else NEGATIVE
		"num":
			return NEGATIVE if String(e.text).begins_with("-") else ATOM
	return ATOM


## An expression as code, with only the brackets it needs.
static func text_of(e: Dictionary) -> String:
	match e.t:
		"num", "word":
			return e.text
		"var":
			return e.name
		"input":
			return "input(%d)" % e.number if e.has("number") else "input(%s)" % quoted(e.name)
		"input_at":
			return "input(%s)" % text_of(e.a)
		"call":
			var args := PackedStringArray()
			for a: Dictionary in e.args:
				args.append(text_of(a))
			return "%s(%s)" % [e.f, ", ".join(args)]
		"un":
			if e.op == "not":
				return "not " + _inside(e.a, NOT)
			return "-" + _inside(e.a, NEGATIVE)
		"bin":
			var mine := strength(e)
			if mine == POWER:   # its base can only be a name, a number, a call or brackets
				return "%s ^ %s" % [_inside(e.a, ATOM), _inside(e.b, NEGATIVE)]
			if mine == COMPARISON:   # one at a time: a < b < c can't be written without brackets
				return "%s %s %s" % [_inside(e.a, SUM), e.op, _inside(e.b, SUM)]
			return "%s %s %s" % [_inside(e.a, mine), e.op, _inside(e.b, mine + 1)]
	return "0"


static func _inside(e: Dictionary, least: int) -> String:
	return text_of(e) if strength(e) >= least else "(%s)" % text_of(e)


static func quoted(text: String) -> String:
	return "\"%s\"" % text.replace("\\", "\\\\").replace("\"", "\\\"")


## Statements as code, `depth` tabs in.
static func code_of(list: Array, depth := 0) -> String:
	var out := ""
	var tabs := "\t".repeat(depth)
	for one: Dictionary in list:
		for note: String in one.get("notes", []):
			out += tabs + "#" + note + "\n"
		match one.t:
			"let", "keep":
				out += "%s%s %s = %s\n" % [tabs, one.t, one.name, text_of(one.e)]
			"set":
				out += "%s%s %s %s\n" % [tabs, one.name, one.op, text_of(one.e)]
			"output":
				out += "%soutput(%s, %s)\n" % [tabs, quoted(one.name), text_of(one.e)]
			"break":
				out += tabs + "break\n"
			"while":
				out += "%swhile %s {\n%s%s}\n" % [tabs, text_of(one.cond), code_of(one.body, depth + 1), tabs]
			"if":
				for i in one.branches.size():
					var branch: Array = one.branches[i]
					out += "%s%s %s {\n%s" % [tabs if i == 0 else tabs + "} else ", "if", text_of(branch[0]), code_of(branch[1], depth + 1)]
				if one.otherwise != null:
					out += "%s} else {\n%s" % [tabs, code_of(one.otherwise, depth + 1)]
				out += tabs + "}\n"
	return out
