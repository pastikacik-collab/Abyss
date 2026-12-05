extends Node3D
## Starts a local host by default. Launch another instance with --join=127.0.0.1.

@onready var _players: PlayerRegistry = $World/Players
@onready var _match_director: MatchDirector = $MatchDirector
@onready var _status_label: Label = $HUD/Status


func _ready() -> void:
	NetworkSession.peer_connected.connect(_on_peer_connected)
	NetworkSession.peer_disconnected.connect(_on_peer_disconnected)
	NetworkSession.connection_failed.connect(_on_connection_failed)
	var error: Error = NetworkSession.start_from_args()
	if error != OK:
		if DisplayServer.get_name() == "headless":
			get_tree().quit(1)
		return
	if multiplayer.is_server():
		_match_director.start_match()
		($ExtractionService as ExtractionService).register_point("test_exit", Vector3(0.0, 0.0, -20.0))
		($ZoneController as ZoneController).start_zone(Vector3.ZERO, 50.0, 8.0, 1200.0)
		($World/Bots as BotDirector).spawn_bot(Vector3(8.0, 0.0, 0.0))
		($World/Bots as BotDirector).spawn_bot(Vector3(-8.0, 0.0, 0.0))
		if DisplayServer.get_name() != "headless":
			_add_server_player(multiplayer.get_unique_id())
		_update_status("Host on :%d | %d players" % [NetworkSession.DEFAULT_PORT, _players.get_player_count()])
	else:
		_update_status("Connecting to server…")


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
	_update_status(message)


func _update_status(message: String) -> void:
	if is_instance_valid(_status_label):
		_status_label.text = "%s\nWASD move | Mouse look | Left click fire | E extract\nSecond instance: --join=127.0.0.1" % message
