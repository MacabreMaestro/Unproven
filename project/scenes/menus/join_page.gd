extends UiPage
## Join World: connects to a world another player hosts (Net.join) and opens it.

@onready var _name: LineEdit = %PlayerName
@onready var _address: LineEdit = %Address
@onready var _port: LineEdit = %Port
@onready var _join: UiButton = %Join
@onready var _status: Label = %Status


func _ready() -> void:
	super()
	_name.text = str(Settings.get_value("multiplayer", "name"))
	_address.text = str(Settings.get_value("multiplayer", "last_address"))
	_port.text = str(int(Settings.get_value("multiplayer", "port")))
	(%Back as UiButton).activated.connect(go_back)
	_join.activated.connect(start)
	_address.text_submitted.connect(func(_text: String) -> void: start())
	Net.join_ended.connect(_on_join_ended)


func start() -> void:
	var address := _address.text.strip_edges()
	var port := _port.text.strip_edges()
	if address.is_empty():
		_status.text = "Enter the address the host gave you."
		return
	if not port.is_valid_int() or int(port) < 1 or int(port) > 65535:
		_status.text = "The port must be a number from 1 to 65535."
		return
	Settings.set_value("multiplayer", "name", Net.clean_name(_name.text))
	Settings.set_value("multiplayer", "last_address", address)
	_join.disabled = true
	_status.text = "Connecting and receiving the world…"
	Net.join(address, int(port))


func _on_join_ended(problem: String) -> void:
	_join.disabled = false
	_status.text = problem
	if problem.is_empty():
		Game.play_shared()


func go_back() -> void:
	Net.cancel_join()
	super()
