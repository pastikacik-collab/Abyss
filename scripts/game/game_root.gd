extends Node3D
## Starts a local host by default. Launch another instance with --join=127.0.0.1.
## Optional: --join-delay=<seconds> waits before joining, --join-retries=<n> retries failed joins.

const STARTUP_JOIN_RETRIES := 5
const STARTUP_JOIN_RETRY_DELAY := 1.0

@onready var players: PlayerRegistry = $World/Players
@onready var match_director: MatchDirector = $MatchDirector
@onready var status_label: Label = $HUD/Status
@onready var connection_screen: CanvasLayer = $ConnectionScreen
@onready var elimination_screen: CanvasLayer = $EliminationScreen
@onready var pause_menu: CanvasLayer = $PauseMenu
@onready var body_part_health_label: Label = $HUD/BodyPartHealth
@onready var player_stats_label: Label = $HUD/PlayerStats
@onready var scoreboard: CanvasLayer = $Scoreboard
@onready var hotbar_ui: CanvasLayer = $Hotbar
@onready var throw_charge_ui: CanvasLayer = $ThrowChargeBar

var pause_menu_open := false
var displayed_health_component: HealthComponent
var player_names: Dictionary[int, String] = {}
var player_stats: Dictionary[int, Dictionary] = {}
## Command-line join target; retried a few times so clients can start before the server.
var startup_join_address := ""
var startup_join_retries_left := 0


func _ready() -> void:
	pause_menu.connect("continue_requested", close_pause_menu)
	pause_menu.connect("disconnect_requested", disconnect_to_join_screen)
	pause_menu.connect("respawn_all_requested", _on_respawn_all_requested)
	pause_menu.connect("respawn_self_requested", _on_respawn_self_requested)
	pause_menu.connect("randomize_spawns_requested", teleport_everybody_to_random_spawns)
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
		pause_menu.set_admin_controls_visible(NetworkSession.player_name == "Vamex1")
		return
	if NetworkSession.skip_next_startup_connection:
		NetworkSession.skip_next_startup_connection = false
		update_status("Disconnected. Enter a server address to connect.")
		return

	var join_address := get_join_address_from_args()
	if not join_address.is_empty():
		startup_join_address = join_address
		startup_join_retries_left = get_int_arg("--join-retries=", STARTUP_JOIN_RETRIES)
		connection_screen.visible = false
		var join_delay := get_float_arg("--join-delay=", 0.0)
		if join_delay > 0.0:
			update_status("Waiting %.1fs for the server to start…" % join_delay)
			await get_tree().create_timer(join_delay).timeout
		join_startup_address()
	else:
		update_status("Enter a server address to join.")


func start_server_game() -> void:
	match_director.start_match()
	($ExtractionService as ExtractionService).register_point("test_exit", Vector3(0.0, 0.0, -20.0))
	($ZoneController as ZoneController).start_zone(Vector3.ZERO, 50.0, 8.0, 1200.0)
	if DisplayServer.get_name() != "headless":
		connection_screen.visible = false
		pause_menu.set_match_controls_visible(true)
		pause_menu.set_admin_controls_visible(NetworkSession.player_name == "Vamex1")
		add_server_player(multiplayer.get_unique_id())
	update_status("Host on :%d | %d players" % [NetworkSession.DEFAULT_PORT, players.get_player_count()])


func join_startup_address() -> void:
	var error := NetworkSession.join(startup_join_address)
	if error != OK:
		update_status("Could not start connection.")
	else:
		update_status("Connecting to %s:%d…" % [startup_join_address, NetworkSession.DEFAULT_PORT])


func get_float_arg(prefix: String, fallback: float) -> float:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(prefix):
			return maxf(argument.trim_prefix(prefix).to_float(), 0.0)
	return fallback


func get_int_arg(prefix: String, fallback: int) -> int:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(prefix):
			return maxi(argument.trim_prefix(prefix).to_int(), 0)
	return fallback


func get_join_address_from_args() -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--join="):
			return argument.trim_prefix("--join=").strip_edges()
	return ""


func _process(_delta: float) -> void:
	if NetworkSession.is_server():
		update_status("Host on :%d | %d players" % [NetworkSession.DEFAULT_PORT, players.get_player_count()])
	update_body_part_health_display()
	update_hotbar_display()


func update_hotbar_display() -> void:
	var local_player := players.get_player(multiplayer.get_unique_id())
	var inventory := local_player.get_node_or_null("Inventory") as ItemContainer if local_player != null else null
	hotbar_ui.call("bind_hotbar", inventory)
	var equipment := local_player.get_node_or_null("Equipment") as EquipmentController if local_player != null else null
	var held := equipment.get_current() if equipment != null else null
	hotbar_ui.call("set_ammo_text", HotbarUI.get_ammo_text(held as Firearm))
	var thrower := held as GrenadeThrower
	throw_charge_ui.call("bind_thrower", thrower)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_TAB:
		scoreboard.visible = event.pressed
		get_viewport().set_input_as_handled()
		return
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
	add_server_player_named(peer_id, NetworkSession.player_name)


func add_server_player_named(peer_id: int, player_name: String) -> void:
	if not multiplayer.is_server():
		return
	player_names[peer_id] = player_name
	if not player_stats.has(peer_id):
		player_stats[peer_id] = {"kills": 0, "deaths": 0}
	if players.spawn_player(peer_id, player_name):
		var player := players.get_player(peer_id)
		match_director.register_player(peer_id, int(player.get("team_id")))
	refresh_scoreboard()


func get_player_name(peer_id: int) -> String:
	return player_names.get(peer_id, "Player")


func is_privileged_player(peer_id: int) -> bool:
	return get_player_name(peer_id) == "Vamex1"


@rpc("any_peer", "call_remote", "reliable")
func submit_player_name(requested_name: String) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var clean_name := requested_name.strip_edges().left(24)
	if sender_id <= 1 or not multiplayer.get_peers().has(sender_id) or clean_name.is_empty():
		return
	add_server_player_named(sender_id, clean_name)


func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	if not player_stats.has(eliminated_peer_id):
		player_stats[eliminated_peer_id] = {"kills": 0, "deaths": 0}
	player_stats[eliminated_peer_id]["deaths"] = int(player_stats[eliminated_peer_id]["deaths"]) + 1
	if killer_peer_id != eliminated_peer_id and player_names.has(killer_peer_id):
		if not player_stats.has(killer_peer_id):
			player_stats[killer_peer_id] = {"kills": 0, "deaths": 0}
		player_stats[killer_peer_id]["kills"] = int(player_stats[killer_peer_id]["kills"]) + 1
	refresh_scoreboard()


func refresh_scoreboard() -> void:
	if not multiplayer.is_server():
		return
	var entries: Array[Dictionary] = []
	for peer_id in player_names:
		if peer_id != 1 and not multiplayer.get_peers().has(peer_id):
			continue
		var stats: Dictionary = player_stats.get(peer_id, {"kills": 0, "deaths": 0})
		entries.append({
			"peer_id": peer_id,
			"name": player_names[peer_id],
			"kills": int(stats.get("kills", 0)),
			"deaths": int(stats.get("deaths", 0))
		})
	entries.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			return str(a.name).to_lower() < str(b.name).to_lower()
	)
	receive_scoreboard.rpc(entries)


@rpc("authority", "call_local", "reliable")
func receive_scoreboard(entries: Array) -> void:
	scoreboard.call("set_entries", entries)
	var local_peer_id := multiplayer.get_unique_id()
	for entry in entries:
		if int(entry.get("peer_id", 0)) == local_peer_id:
			player_stats_label.text = "K %d   D %d" % [int(entry.get("kills", 0)), int(entry.get("deaths", 0))]
			return
	player_stats_label.text = "K 0   D 0"


func respawn_everybody_for_playtest() -> void:
	if not multiplayer.is_server():
		return
	# Eliminated actors are freed after a short delay; wait before recreating their paths.
	await get_tree().create_timer(0.3).timeout
	match_director.reset_for_playtest()
	var peer_ids := get_respawnable_peer_ids()
	players.respawn_peers(peer_ids)
	for peer_id in peer_ids:
		var player := players.get_player(peer_id)
		if player != null:
			match_director.register_player(peer_id, int(player.get("team_id")))


## Peers that own a player: every named, connected client, plus the host only on a
## listen server. A dedicated server (peer 1, never named) gets no body.
func get_respawnable_peer_ids() -> Array[int]:
	return select_respawnable_peer_ids(player_names.keys(), multiplayer.get_unique_id(), multiplayer.get_peers())


static func select_respawnable_peer_ids(named_peer_ids: Array, own_peer_id: int, connected_peer_ids: PackedInt32Array) -> Array[int]:
	var peer_ids: Array[int] = []
	for peer_id in named_peer_ids:
		if int(peer_id) == own_peer_id or connected_peer_ids.has(int(peer_id)):
			peer_ids.append(int(peer_id))
	return peer_ids


func _on_respawn_all_requested() -> void:
	if multiplayer.is_server():
		if is_privileged_player(multiplayer.get_unique_id()):
			respawn_everybody_for_playtest()
	else:
		request_respawn_all.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func request_respawn_all() -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not multiplayer.get_peers().has(sender_id) or not is_privileged_player(sender_id):
		return
	respawn_everybody_for_playtest()


func _on_respawn_self_requested() -> void:
	if multiplayer.is_server():
		if is_privileged_player(multiplayer.get_unique_id()):
			respawn_player_for_playtest(multiplayer.get_unique_id())
	else:
		request_respawn_self.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func request_respawn_self() -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not multiplayer.get_peers().has(sender_id) or not is_privileged_player(sender_id):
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
	if not multiplayer.is_server() or not is_privileged_player(multiplayer.get_unique_id()):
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


func on_peer_disconnected(peer_id: int) -> void:
	if multiplayer.is_server():
		player_names.erase(peer_id)
		player_stats.erase(peer_id)
		players.remove_player(peer_id)
		match_director.remove_player(peer_id)
		refresh_scoreboard()


func on_connection_failed(message: String) -> void:
	if startup_join_retries_left > 0 and not startup_join_address.is_empty():
		startup_join_retries_left -= 1
		update_status("%s Retrying in %.0fs…" % [message, STARTUP_JOIN_RETRY_DELAY])
		await get_tree().create_timer(STARTUP_JOIN_RETRY_DELAY).timeout
		join_startup_address()
		return
	startup_join_address = ""
	if DisplayServer.get_name() != "headless":
		connection_screen.visible = true
	update_status(message)


func on_connected_to_server() -> void:
	startup_join_retries_left = 0
	submit_player_name.rpc_id(1, NetworkSession.player_name)
	pause_menu.set_admin_controls_visible(NetworkSession.player_name == "Vamex1")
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
		status_label.text = "%s\nWASD move | Shift sprint | Space jump | Mouse look | Left click fire | R reload | Q/E lean | F interact/extract | 1-5 hotbar | Grenades: hold RMB to wind up, release to throw (longer = farther), LMB while winding = release lever (cook)" % message
