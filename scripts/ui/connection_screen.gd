extends CanvasLayer
## Lets a player enter the address of an authoritative game server.

@onready var _address_field: LineEdit = $Center/Panel/Margin/Content/Address
@onready var _join_button: Button = $Center/Panel/Margin/Content/JoinButton
@onready var _status_label: Label = $Center/Panel/Margin/Content/Status


func _ready() -> void:
	_address_field.text = str(GameSettings.get_setting("network", "last_server_address", "5.222.67.134"))
	_join_button.pressed.connect(_join_server)
	_address_field.text_submitted.connect(_on_address_submitted)
	NetworkSession.connected_to_server.connect(_on_connected_to_server)
	NetworkSession.connection_failed.connect(_on_connection_failed)


func _join_server() -> void:
	var address := _address_field.text.strip_edges()
	if address.is_empty():
		_status_label.text = "Enter a server IP address or hostname."
		return

	_join_button.disabled = true
	_status_label.text = "Connecting to %s:%d…" % [address, NetworkSession.DEFAULT_PORT]
	var error := NetworkSession.join(address)
	if error != OK:
		_join_button.disabled = false
		return
	GameSettings.set_setting("network", "last_server_address", address)


func _on_address_submitted(_text: String) -> void:
	_join_server()


func _on_connected_to_server() -> void:
	_join_button.disabled = false
	visible = false


func _on_connection_failed(message: String) -> void:
	_join_button.disabled = false
	_status_label.text = message
	visible = true
