extends Node3D
## Starts a local host by default. Launch another instance with --join=127.0.0.1.

@onready var _players: PlayerRegistry = $World/Players
@onready var _match_director: MatchDirector = $MatchDirector
@onready var _status_label: Label = $HUD/Status
@onready var _connection_screen: CanvasLayer = $ConnectionScreen


func _ready() -> void:
	NetworkSession.peer_connected.connect(_on_peer_connected)
	NetworkSession.peer_disconnected.connect(_on_peer_disconnected)
	NetworkSession.connected_to_server.connect(_on_connected_to_server)
	NetworkSession.connection_failed.connect(_on_connection_failed)
	if DisplayServer.get_name() == "headless":
		_connection_screen.visible = false
		var error := NetworkSession.host()
		if error != OK:
			get_tree().quit(1)
			return
		_start_server_game()
		return

	var join_address := _get_join_address_from_args()
	if not join_address.is_empty():
		var error := NetworkSession.join(join_address)
		if error != OK:
			_update_status("Could not start connection.")
		else:
			_connection_screen.visible = false
			_update_status("Connecting to %s:%d…" % [join_address, NetworkSession.DEFAULT_PORT])
	else:
		_update_status("Enter a server address to join.")


func _start_server_game() -> void:
	_match_director.start_match()
	($ExtractionService as ExtractionService).register_point("test_exit", Vector3(0.0, 0.0, -20.0))
	($ZoneController as ZoneController).start_zone(Vector3.ZERO, 50.0, 8.0, 1200.0)
	($World/Bots as BotDirector).spawn_bot(Vector3(8.0, 0.0, 0.0))
	($World/Bots as BotDirector).spawn_bot(Vector3(-8.0, 0.0, 0.0))
	if DisplayServer.get_name() != "headless":
		_connection_screen.visible = false
		_add_server_player(multiplayer.get_unique_id())
	_update_status("Host on :%d | %d players" % [NetworkSession.DEFAULT_PORT, _players.get_player_count()])


func _get_join_address_from_args() -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--join="):
			return argument.trim_prefix("--join=").strip_edges()
	return ""


func _process(_delta: float) -> void:
	if NetworkSession.is_server():
		_update_status("Host on :%d | %d players" % [NetworkSession.DEFAULT_PORT, _players.get_player_count()])


func _add_server_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	if _players.spawn_player(peer_id):
		var player := _players.get_player(peer_id)
		_match_director.register_player(peer_id, int(player.get("team_id")))


func _on_peer_connected(peer_id: int) -> void:
	_add_server_player(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	if multiplayer.is_server():
		_players.remove_player(peer_id)
		_match_director.remove_player(peer_id)


func _on_connection_failed(message: String) -> void:
	if DisplayServer.get_name() != "headless":
		_connection_screen.visible = true
	_update_status(message)


func _on_connected_to_server() -> void:
	_update_status("Connected to server.")


func _update_status(message: String) -> void:
	if is_instance_valid(_status_label):
		_status_label.text = "%s\nWASD move | Mouse look | Left click fire | E extract\nSecond instance: --join=127.0.0.1" % message
