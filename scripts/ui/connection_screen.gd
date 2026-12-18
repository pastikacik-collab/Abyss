extends CanvasLayer
## Lets a player enter the address of an authoritative game server.

@onready var address_field: LineEdit = $Center/Panel/Margin/Content/Address
@onready var name_field: LineEdit = $Center/Panel/Margin/Content/PlayerName
@onready var join_button: Button = $Center/Panel/Margin/Content/JoinButton
@onready var status_label: Label = $Center/Panel/Margin/Content/Status


func _ready() -> void:
	name_field.text = NetworkSession.player_name
	address_field.text = str(GameSettings.get_setting("network", "last_server_address", "5.222.67.134"))
	join_button.pressed.connect(join_server)
	address_field.text_submitted.connect(on_address_submitted)
	NetworkSession.connected_to_server.connect(on_connected_to_server)
	NetworkSession.connection_failed.connect(on_connection_failed)


func join_server() -> void:
	var entered_name := name_field.text.strip_edges()
	if entered_name.is_empty():
		status_label.text = "Enter a player name."
		return
	NetworkSession.player_name = entered_name
	var address := address_field.text.strip_edges()
	if address.is_empty():
		status_label.text = "Enter a server IP address or hostname."
		return

	join_button.disabled = true
	status_label.text = "Connecting to %s:%d…" % [address, NetworkSession.DEFAULT_PORT]
	var error := NetworkSession.join(address)
	if error != OK:
		join_button.disabled = false
		return
	GameSettings.set_setting("network", "last_server_address", address)


func on_address_submitted(submitted_text: String) -> void:
	address_field.text = submitted_text
	join_server()


func on_connected_to_server() -> void:
	join_button.disabled = false
	visible = false


func on_connection_failed(message: String) -> void:
	join_button.disabled = false
	status_label.text = message
	visible = true
