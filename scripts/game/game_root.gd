extends Node3D
## Starts a local host by default. Launch another instance with --join=127.0.0.1.

@onready var players: PlayerRegistry = $World/Players
@onready var match_director: MatchDirector = $MatchDirector
@onready var status_label: Label = $HUD/Status
@onready var connection_screen: CanvasLayer = $ConnectionScreen
@onready var elimination_screen: CanvasLayer = $EliminationScreen


func _ready() -> void:
	NetworkSession.peer_connected.connect(on_peer_connected)
	NetworkSession.peer_disconnected.connect(on_peer_disconnected)
	NetworkSession.connected_to_server.connect(on_connected_to_server)
	NetworkSession.connection_failed.connect(on_connection_failed)
	if DisplayServer.get_name() == "headless":
		connection_screen.visible = false
		var error := NetworkSession.host()
		if error != OK:
			get_tree().quit(1)
			return
		start_server_game()
		return

	var join_address := get_join_address_from_args()
	if not join_address.is_empty():
		var error := NetworkSession.join(join_address)
		if error != OK:
			update_status("Could not start connection.")
		else:
			connection_screen.visible = false
			update_status("Connecting to %s:%d…" % [join_address, NetworkSession.DEFAULT_PORT])
	else:
		update_status("Enter a server address to join.")


func start_server_game() -> void:
	match_director.start_match()
	($ExtractionService as ExtractionService).register_point("test_exit", Vector3(0.0, 0.0, -20.0))
	($ZoneController as ZoneController).start_zone(Vector3.ZERO, 50.0, 8.0, 1200.0)
	($World/Bots as BotDirector).spawn_bot(Vector3(8.0, 0.0, 0.0))
	($World/Bots as BotDirector).spawn_bot(Vector3(-8.0, 0.0, 0.0))
	if DisplayServer.get_name() != "headless":
		connection_screen.visible = false
		add_server_player(multiplayer.get_unique_id())
	update_status("Host on :%d | %d players" % [NetworkSession.DEFAULT_PORT, players.get_player_count()])


func get_join_address_from_args() -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--join="):
			return argument.trim_prefix("--join=").strip_edges()
	return ""


func _process(_delta: float) -> void:
	if NetworkSession.is_server():
		update_status("Host on :%d | %d players" % [NetworkSession.DEFAULT_PORT, players.get_player_count()])


func add_server_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	if players.spawn_player(peer_id):
		var player := players.get_player(peer_id)
		match_director.register_player(peer_id, int(player.get("team_id")))


func notify_player_eliminated(peer_id: int) -> void:
	if peer_id == multiplayer.get_unique_id():
		show_elimination_screen()
	else:
		show_elimination_screen.rpc_id(peer_id)


@rpc("authority", "call_remote", "reliable")
func show_elimination_screen() -> void:
	elimination_screen.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var local_player := players.get_player(multiplayer.get_unique_id())
	if local_player != null:
		local_player.call("disable_after_elimination")


func on_peer_connected(peer_id: int) -> void:
	add_server_player(peer_id)


func on_peer_disconnected(peer_id: int) -> void:
	if multiplayer.is_server():
		players.remove_player(peer_id)
		match_director.remove_player(peer_id)


func on_connection_failed(message: String) -> void:
	if DisplayServer.get_name() != "headless":
		connection_screen.visible = true
	update_status(message)


func on_connected_to_server() -> void:
	update_status("Connected to server.")


func update_status(message: String) -> void:
	if is_instance_valid(status_label):
		status_label.text = "%s\nWASD move | Shift sprint | Space jump | Mouse look | Left click fire | R reload | E extract" % message
