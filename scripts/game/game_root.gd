extends Node3D
## Starts a local host by default. Launch another instance with --join=127.0.0.1.

@onready var players: PlayerRegistry = $World/Players
@onready var match_director: MatchDirector = $MatchDirector
@onready var status_label: Label = $HUD/Status
@onready var connection_screen: CanvasLayer = $ConnectionScreen
@onready var elimination_screen: CanvasLayer = $EliminationScreen
@onready var pause_menu: CanvasLayer = $PauseMenu
@onready var body_part_health_label: Label = $HUD/BodyPartHealth

var pause_menu_open := false
var displayed_health_component: HealthComponent


func _ready() -> void:
	pause_menu.connect("continue_requested", close_pause_menu)
	pause_menu.connect("disconnect_requested", disconnect_to_join_screen)
	pause_menu.connect("respawn_all_requested", _on_respawn_all_requested)
	pause_menu.connect("respawn_self_requested", _on_respawn_self_requested)
	pause_menu.connect("randomize_spawns_requested", teleport_everybody_to_random_spawns)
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
		pause_menu.set_match_controls_visible(true)
		return
	if NetworkSession.skip_next_startup_connection:
		NetworkSession.skip_next_startup_connection = false
		update_status("Disconnected. Enter a server address to connect.")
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
	if DisplayServer.get_name() != "headless":
		connection_screen.visible = false
		pause_menu.set_match_controls_visible(true)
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
	update_body_part_health_display()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed and not event.echo:
		if not connection_screen.visible:
			toggle_pause_menu()
			get_viewport().set_input_as_handled()


func toggle_pause_menu() -> void:
	set_pause_menu_open(not pause_menu_open)


func close_pause_menu() -> void:
	set_pause_menu_open(false)


func set_pause_menu_open(open: bool) -> void:
	pause_menu_open = open
	pause_menu.visible = open
	var local_player := players.get_player(multiplayer.get_unique_id())
	if local_player != null:
		local_player.set("menu_open", open)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED


func disconnect_to_join_screen() -> void:
	NetworkSession.close_session()
	NetworkSession.skip_next_startup_connection = true
	get_tree().change_scene_to_file("res://scenes/game/game_root.tscn")


func add_server_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	if players.spawn_player(peer_id):
		var player := players.get_player(peer_id)
		match_director.register_player(peer_id, int(player.get("team_id")))


func respawn_everybody_for_playtest() -> void:
	if not multiplayer.is_server():
		return
	# Eliminated actors are freed after a short delay; wait before recreating their paths.
	await get_tree().create_timer(0.3).timeout
	match_director.reset_for_playtest()
	var peer_ids: Array[int] = [multiplayer.get_unique_id()]
	for peer_id in multiplayer.get_peers():
		peer_ids.append(int(peer_id))
	players.respawn_peers(peer_ids)
	for peer_id in peer_ids:
		var player := players.get_player(peer_id)
		if player != null:
			match_director.register_player(peer_id, int(player.get("team_id")))


func _on_respawn_all_requested() -> void:
	if multiplayer.is_server():
		respawn_everybody_for_playtest()
	else:
		request_respawn_all.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func request_respawn_all() -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id > 1 and not multiplayer.get_peers().has(sender_id):
		return
	respawn_everybody_for_playtest()


func _on_respawn_self_requested() -> void:
	if multiplayer.is_server():
		respawn_player_for_playtest(multiplayer.get_unique_id())
	else:
		request_respawn_self.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func request_respawn_self() -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not multiplayer.get_peers().has(sender_id):
		return
	respawn_player_for_playtest(sender_id)


func respawn_player_for_playtest(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	# Let an eliminated actor finish freeing before MultiplayerSpawner reuses its name.
	await get_tree().create_timer(0.3).timeout
	if match_director.phase == MatchDirector.Phase.COMPLETE:
		match_director.reset_for_playtest()
		for player in players.get_players():
			var player_state := player.get_node_or_null("State") as PlayerState
			if player_state != null and player_state.status == PlayerState.LifeStatus.ALIVE:
				match_director.register_player(int(player.get("peer_id")), int(player.get("team_id")))
	players.respawn_peers([peer_id])
	var respawned_player := players.get_player(peer_id)
	if respawned_player != null:
		match_director.register_player(peer_id, int(respawned_player.get("team_id")))


func teleport_everybody_to_random_spawns() -> void:
	if not multiplayer.is_server():
		return
	for player in players.get_players():
		player.call("teleport_for_playtest", players.get_random_spawn_position())


func notify_player_eliminated(peer_id: int) -> void:
	if peer_id == multiplayer.get_unique_id():
		show_elimination_screen()
	else:
		show_elimination_screen.rpc_id(peer_id)


@rpc("authority", "call_remote", "reliable")
func show_elimination_screen() -> void:
	elimination_screen.visible = true
	pause_menu.set_self_respawn_visible(true)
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


func update_body_part_health_display() -> void:
	var local_player := players.get_player(multiplayer.get_unique_id())
	var health := local_player.get_node_or_null("Health") as HealthComponent if local_player != null else null
	if health != displayed_health_component:
		if is_instance_valid(displayed_health_component):
			if displayed_health_component.body_part_health_changed.is_connected(_on_body_part_health_changed):
				displayed_health_component.body_part_health_changed.disconnect(_on_body_part_health_changed)
		displayed_health_component = health
		if is_instance_valid(displayed_health_component):
			displayed_health_component.body_part_health_changed.connect(_on_body_part_health_changed)
		refresh_body_part_health_text()


func _on_body_part_health_changed(_health: Dictionary, _maximums: Dictionary) -> void:
	refresh_body_part_health_text()


func refresh_body_part_health_text() -> void:
	if not is_instance_valid(displayed_health_component):
		body_part_health_label.text = "BODY HEALTH"
		return
	var health := displayed_health_component
	body_part_health_label.text = "BODY HEALTH\nHEAD  %d / %d\nTORSO  %d / %d\nSTOMACH  %d / %d\nLOWER  %d / %d" % [
		roundi(float(health.body_part_health.get("head", 0.0))),
		roundi(float(health.body_part_maximums.get("head", 0.0))),
		roundi(float(health.body_part_health.get("torso", 0.0))),
		roundi(float(health.body_part_maximums.get("torso", 0.0))),
		roundi(float(health.body_part_health.get("stomach", 0.0))),
		roundi(float(health.body_part_maximums.get("stomach", 0.0))),
		roundi(float(health.body_part_health.get("lower", 0.0))),
		roundi(float(health.body_part_maximums.get("lower", 0.0)))
	]


func update_status(message: String) -> void:
	if is_instance_valid(status_label):
		status_label.text = "%s\nWASD move | Shift sprint | Space jump | Mouse look | Left click fire | R reload | Q/E lean | F interact/extract" % message
