extends Node3D
## A client shows the start screen (MainMenu). With --join=<address> it skips that and joins.
## Run with --headless it is a dedicated server and never builds the menu.
## Optional: --join-delay=<seconds> waits before joining, --join-retries=<n> retries failed joins.

## What this instance does first; see choose_startup.
enum Startup { HOST, JOIN, MENU }

const STARTUP_JOIN_RETRIES := 5
const STARTUP_JOIN_RETRY_DELAY := 1.0

@onready var players: PlayerRegistry = $World/Players
@onready var match_director: MatchDirector = $MatchDirector
@onready var status_label: Label = $HUD/Status
@onready var elimination_screen: CanvasLayer = $EliminationScreen
@onready var pause_menu: CanvasLayer = $PauseMenu
@onready var body_part_health_display: Control = $HUD/BodyPartHealth
@onready var scoreboard: CanvasLayer = $Scoreboard
@onready var hotbar_ui: CanvasLayer = $Hotbar
@onready var throw_charge_ui: CanvasLayer = $ThrowChargeBar
@onready var match_hud: MatchHud = $MatchHud
@onready var match_settings_screen: MatchSettingsScreen = $MatchSettingsScreen
@onready var elimination_message: Label = $EliminationScreen/Center/Panel/Content/Message
@onready var elimination_hint: Label = $EliminationScreen/Center/Panel/Content/Hint
@onready var interaction_service: InteractionService = $InteractionService
@onready var loot_service: Node = $LootService
@onready var inventory_service: InventoryService = $InventoryService

var pause_menu_open := false
## Client: the start screen. Null until it is first needed: never on a headless server, and not
## while --join= works.
var main_menu: MainMenu
## Client: the transport to a server was up in this scene.
var joined_server: bool = false
var medical_use_bar: MedicalUseBar
var stamina_bar: StaminaBar
var player_names: Dictionary[int, String] = {}
var player_stats: Dictionary[int, Dictionary] = {}
## Command-line join target; retried a few times so clients can start before the server.
var startup_join_address := ""
var startup_join_retries_left := 0
## Client: follows a teammate after dying in Team Deathmatch. Null on a headless server.
var spectator: SpectatorCamera
## Bumped on every elimination and new round, so a stale "start spectating" timer does nothing.
var elimination_serial := 0
## Client: the crosshair dot and "F  <action>" text. Null on a headless server.
var interaction_prompt: InteractionPrompt
## Client: the backpack window (Tab). Null on a headless server.
var backpack_window: BackpackWindow
## Client: the Team Deathmatch buy screen (B). Null on a headless server.
var buy_menu: BuyMenu
## Client: who killed whom, top right. Null on a headless server.
var kill_feed: KillFeed
## Client, admin only: edits the buy screen's prices. Null on a headless server.
var item_prices_screen: ItemPricesScreen
## The round phase in the last match state, to open the buy screen when a freeze time starts.
var last_round_phase := -1
## Server: the sandbox test loot is put down once per session.
var sandbox_loot_spawned := false
## The loaded map (a MapCatalog id), and its WorldEnvironment (null if it has none).
var current_map_id := MapCatalog.DEFAULT
var world_environment: WorldEnvironment

## How fast the screen follows a change in blood, in saturation per second.
const SATURATION_FADE_SPEED := 0.5
const ADMIN_NAME := "Vamex1"
## The shrinking sandbox zone hurts players outside it. It has no visuals yet, so it stays off.
const ZONE_ENABLED := false
## Seconds the elimination screen shows in Team Deathmatch before spectating starts.
const SPECTATE_DELAY := 2.0
## Sandbox test loot: item id and count, laid out in a row next to the first player spawn.
const SANDBOX_LOOT: Array[Array] = [
	["ammo_556", 30], ["ammo_545", 30], ["grenade_frag", 1], ["grenade_smoke", 1], ["rifle_ak74m", 1], ["launcher_rpg7", 4],
	["gauze", 2], ["tourniquet", 1], ["body_armor", 1], ["helmet", 1],
]
const SANDBOX_LOOT_SPACING := 0.8
## Sandbox crate contents: item id and count.
const SANDBOX_CRATE_ITEMS: Array[Array] = [["ammo_556", 60], ["ammo_545", 30], ["grenade_frag", 1], ["grenade_smoke", 1], ["gauze", 2], ["tourniquet", 1]]


## Before the children enter the tree: give the terrain a level-of-detail target, so it doesn't
## look for a camera at startup (there is none until a player spawns, and never on a server).
func _enter_tree() -> void:
	var terrain := get_map_node("Terrain3D")
	if terrain != null:
		terrain.set("clipmap_target", self)


func _ready() -> void:
	world_environment = get_map_node("WorldEnvironment") as WorldEnvironment
	pause_menu.connect("continue_requested", close_pause_menu)
	pause_menu.connect("disconnect_requested", return_to_main_menu)
	pause_menu.connect("respawn_all_requested", _on_respawn_all_requested)
	pause_menu.connect("respawn_self_requested", _on_respawn_self_requested)
	pause_menu.connect("randomize_spawns_requested", teleport_everybody_to_random_spawns)
	pause_menu.connect("match_settings_requested", open_match_settings)
	pause_menu.debug_projectiles_toggled.connect(func(enabled: bool) -> void: send_admin_request(&"set_debug_projectiles", [enabled]))
	match_settings_screen.start_requested.connect(func(settings: Dictionary) -> void: send_admin_request(&"apply_match_settings", [settings]))
	match_settings_screen.team_change_requested.connect(func(peer_id: int, team_id: int) -> void: send_admin_request(&"set_player_team", [peer_id, team_id]))
	match_settings_screen.shuffle_requested.connect(func() -> void: send_admin_request(&"shuffle_teams"))
	match_settings_screen.end_match_requested.connect(func() -> void: send_admin_request(&"end_match"))
	match_settings_screen.close_requested.connect(close_pause_menu)
	match_director.match_state_changed.connect(_on_match_state_changed)
	match_director.match_started.connect(reset_player_stats)
	match_hud.bind_director(match_director)
	stamina_bar = StaminaBar.new()
	stamina_bar.name = "StaminaBar"
	$HUD.add_child(stamina_bar)
	var hit_marker := HitMarker.new()
	hit_marker.name = "HitMarker"
	$HUD.add_child(hit_marker)
	($World/ProjectileService as ProjectileService).hit_confirmed.connect(hit_marker.show_hit)
	if DisplayServer.get_name() != "headless":
		spectator = SpectatorCamera.new()
		spectator.name = "SpectatorCamera"
		spectator.registry = players
		spectator.target_changed.connect(match_hud.set_spectating)
		add_child(spectator)
		interaction_prompt = InteractionPrompt.new()
		interaction_prompt.name = "InteractionPrompt"
		add_child(interaction_prompt)
		medical_use_bar = MedicalUseBar.new()
		medical_use_bar.name = "MedicalUseBar"
		add_child(medical_use_bar)
		backpack_window = BackpackWindow.new()
		backpack_window.name = "BackpackWindow"
		backpack_window.close_requested.connect(close_backpack)
		add_child(backpack_window)
		kill_feed = KillFeed.new()
		kill_feed.name = "KillFeed"
		add_child(kill_feed)
		buy_menu = BuyMenu.new()
		buy_menu.name = "BuyMenu"
		buy_menu.buy_requested.connect(match_director.send_buy)
		add_child(buy_menu)
		match_director.buy_result_received.connect(buy_menu.show_result)
		item_prices_screen = ItemPricesScreen.new()
		item_prices_screen.name = "ItemPricesScreen"
		item_prices_screen.price_change_requested.connect(func(item_id: String, price: int) -> void: send_admin_request(&"set_item_price", [item_id, price]))
		item_prices_screen.money_change_requested.connect(func(key: String, amount: int) -> void: send_admin_request(&"set_money_setting", [key, amount]))
		item_prices_screen.reset_requested.connect(func() -> void:
			send_admin_request(&"reset_item_prices")
			send_admin_request(&"reset_money_settings"))
		item_prices_screen.close_requested.connect(close_pause_menu)
		add_child(item_prices_screen)
		pause_menu.item_prices_requested.connect(open_item_prices)
		inventory_service.crate_opened.connect(_on_crate_opened)
		inventory_service.crate_closed.connect(_on_crate_closed)
		inventory_service.crate_denied.connect(func(_crate_id: String) -> void: interaction_prompt.flash("In use"))
	NetworkSession.peer_connected.connect(on_peer_connected)
	NetworkSession.peer_disconnected.connect(on_peer_disconnected)
	NetworkSession.connected_to_server.connect(on_connected_to_server)
	NetworkSession.connection_failed.connect(on_connection_failed)
	var startup := choose_startup(OS.get_cmdline_user_args(), DisplayServer.get_name() == "headless", NetworkSession.skip_next_startup_connection)
	if startup == Startup.HOST:
		var error := NetworkSession.host(NetworkSession.get_port_from_args())
		if error != OK:
			get_tree().quit(1)
			return
		start_server_game()
		pause_menu.set_match_controls_visible(true)
		pause_menu.set_admin_controls_visible(NetworkSession.player_name == ADMIN_NAME)
		return
	if startup == Startup.MENU:
		var message := NetworkSession.next_menu_message
		NetworkSession.skip_next_startup_connection = false
		NetworkSession.next_menu_message = ""
		update_status("")
		open_main_menu(message)
		return

	startup_join_address = get_join_address_from_args()
	startup_join_retries_left = get_int_arg("--join-retries=", STARTUP_JOIN_RETRIES)
	var join_delay := get_float_arg("--join-delay=", 0.0)
	if join_delay > 0.0:
		update_status("Waiting %.1fs for the server to start…" % join_delay)
		await get_tree().create_timer(join_delay).timeout
	join_startup_address()


## Headless always hosts. A client joins the --join= address, unless it is coming back from a match
## (the arguments are still there then); everything else gets the start screen.
static func choose_startup(arguments: PackedStringArray, headless: bool, returning_to_menu: bool) -> Startup:
	if headless:
		return Startup.HOST
	if not returning_to_menu and not find_join_address(arguments).is_empty():
		return Startup.JOIN
	return Startup.MENU


func open_main_menu(message: String = "") -> void:
	if main_menu == null:
		main_menu = MainMenu.new()
		main_menu.name = "MainMenu"
		add_child(main_menu)
	main_menu.open(message)


func is_main_menu_open() -> bool:
	return main_menu != null and main_menu.visible


func start_server_game() -> void:
	match_director.set_mode(MatchSettings.mode_from_args(OS.get_cmdline_user_args(), match_director.settings.mode))
	match_director.settings.map = MatchSettings.map_from_args(OS.get_cmdline_user_args(), match_director.settings.map)
	load_map(match_director.settings.map)
	match_director.start_match()
	apply_mode_world()
	match_director.broadcast_match_state()
	if DisplayServer.get_name() != "headless":
		pause_menu.set_match_controls_visible(true)
		pause_menu.set_admin_controls_visible(NetworkSession.player_name == ADMIN_NAME)
		add_server_player(multiplayer.get_unique_id())
	update_status("Host on :%d | %d players" % [NetworkSession.get_port_from_args(), players.get_player_count()])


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
	return find_join_address(OS.get_cmdline_user_args())


static func find_join_address(arguments: PackedStringArray) -> String:
	for argument in arguments:
		if argument.begins_with("--join="):
			return argument.trim_prefix("--join=").strip_edges()
	return ""


func _process(delta: float) -> void:
	if NetworkSession.is_server():
		update_status("Host on :%d | %d players" % [NetworkSession.get_port_from_args(), players.get_player_count()])
	update_body_part_health_display()
	update_screen_saturation(delta)
	update_hotbar_display()
	update_interaction_prompt()
	if is_backpack_open() and not is_local_player_alive():
		close_backpack()
	if is_buy_menu_open() and (not is_local_player_alive() or match_director.get_buy_seconds_left() < 0.0):
		close_buy_menu()
	update_terrain_target()


## Client: the dot and "F  <action>" while the local player looks at something F acts on.
func update_interaction_prompt() -> void:
	if interaction_prompt == null:
		return
	var local_player := get_local_player()
	var action := ""
	if (
		local_player != null
		and not pause_menu_open
		and not is_main_menu_open()
		and not bool(local_player.get("menu_open"))
		and (local_player.get_node("State") as PlayerState).status == PlayerState.LifeStatus.ALIVE
	):
		action = str(interaction_service.get_aimed_target(local_player).action)
	interaction_prompt.set_action(action)


## The terrain's detail follows the camera in use (the player's or the spectator's), or this node
## while there is none.
func update_terrain_target() -> void:
	var terrain := get_map_node("Terrain3D")
	if terrain == null:
		return
	var camera := get_viewport().get_camera_3d()
	var target: Node3D = self
	if camera != null:
		target = camera
	if terrain.get("clipmap_target") != target:
		terrain.set("clipmap_target", target)


func update_hotbar_display() -> void:
	var local_player := players.get_player(multiplayer.get_unique_id())
	var inventory := local_player.get_node_or_null("Inventory") as ItemContainer if local_player != null else null
	var backpack := local_player.get_node_or_null("Backpack") as SpatialContainer if local_player != null else null
	hotbar_ui.call("bind_hotbar", inventory, backpack)
	var equipment := local_player.get_node_or_null("Equipment") as EquipmentController if local_player != null else null
	var held := equipment.get_current() if equipment != null else null
	hotbar_ui.call("set_ammo_text", "" if is_backpack_open() or is_buy_menu_open() else HotbarUI.get_held_text(held))
	var thrower := held as GrenadeThrower
	throw_charge_ui.call("bind_thrower", thrower)
	if medical_use_bar != null:
		medical_use_bar.bind_item(held as MedicalItem)


func _input(event: InputEvent) -> void:
	if is_main_menu_open():
		return
	# Not while typing: the scoreboard's key is a letter.
	if event.is_action("scoreboard") and not get_viewport().gui_get_focus_owner() is LineEdit:
		scoreboard.visible = event.is_pressed()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("buy_menu") and not event.is_echo():
		if is_buy_menu_open():
			close_buy_menu()
			get_viewport().set_input_as_handled()
		elif open_buy_menu():
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("inventory") and not event.is_echo():
		if is_backpack_open():
			close_backpack()
			get_viewport().set_input_as_handled()
		elif open_backpack():
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed and not event.echo:
		if is_buy_menu_open():
			close_buy_menu()
			get_viewport().set_input_as_handled()
			return
		if is_backpack_open():
			close_backpack()
			get_viewport().set_input_as_handled()
			return
		toggle_pause_menu()
		get_viewport().set_input_as_handled()


## This machine's player, or null (not connected, not spawned, or a headless server).
func get_local_player() -> CharacterBody3D:
	if not multiplayer.has_multiplayer_peer():
		return null
	return players.get_player(multiplayer.get_unique_id())


func is_local_player_alive() -> bool:
	var local_player := get_local_player()
	return local_player != null and (local_player.get_node("State") as PlayerState).status == PlayerState.LifeStatus.ALIVE


func is_backpack_open() -> bool:
	return backpack_window != null and backpack_window.is_open()


## Client: opens the local player's hotbar and backpack (and a crate the server let us open), if
## they're alive and no other menu is up.
func open_backpack(crate: LootCrate = null) -> bool:
	if backpack_window == null or pause_menu_open or is_main_menu_open():
		return false
	close_buy_menu()
	var local_player := get_local_player()
	if not is_local_player_alive():
		return false
	var backpack := local_player.get_node_or_null("Backpack") as SpatialContainer
	var hotbar := local_player.get_node_or_null("Inventory") as ItemContainer
	if backpack == null or hotbar == null:
		return false
	backpack_window.open(hotbar, backpack, inventory_service, crate)
	local_player.set("menu_open", true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	return true


## Closing drops any unconfirmed preview; the confirmed layout stays. An open crate is let go.
func close_backpack() -> void:
	if not is_backpack_open():
		return
	var crate_id := backpack_window.get_crate_id()
	backpack_window.close()
	if not crate_id.is_empty():
		inventory_service.close_crate(crate_id)
	var local_player := get_local_player()
	if local_player != null:
		local_player.set("menu_open", false)
	# A dead player's screens decide the mouse themselves.
	if is_local_player_alive():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func is_buy_menu_open() -> bool:
	return buy_menu != null and buy_menu.is_open()


## Client: opens the buy screen while the local player is alive and buy time lasts.
func open_buy_menu() -> bool:
	if buy_menu == null or pause_menu_open or is_main_menu_open() or not is_local_player_alive():
		return false
	if match_director.get_buy_seconds_left() < 0.0:
		return false
	close_backpack()
	var local_player := get_local_player()
	buy_menu.open(match_director, local_player.get_node_or_null("Equipment") as EquipmentController)
	local_player.set("menu_open", true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	return true


func close_buy_menu() -> void:
	if not is_buy_menu_open():
		return
	buy_menu.close()
	var local_player := get_local_player()
	if local_player != null:
		local_player.set("menu_open", false)
	# A dead player's screens decide the mouse themselves.
	if is_local_player_alive() and not pause_menu_open:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _on_crate_opened(crate: LootCrate) -> void:
	if is_backpack_open():
		if backpack_window.get_crate_id() == crate.get_crate_id():
			return
		close_backpack()
	if not open_backpack(crate):
		inventory_service.close_crate(crate.get_crate_id())


## The server ended our crate lease (walked away, idle, ...): the window closes.
func _on_crate_closed(crate_id: String) -> void:
	if is_backpack_open() and backpack_window.get_crate_id() == crate_id:
		backpack_window.close()
		var local_player := get_local_player()
		if local_player != null:
			local_player.set("menu_open", false)
		if is_local_player_alive():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func toggle_pause_menu() -> void:
	set_pause_menu_open(not pause_menu_open)


func close_pause_menu() -> void:
	set_pause_menu_open(false)


func set_pause_menu_open(open: bool) -> void:
	if open:
		close_buy_menu()
	pause_menu_open = open
	pause_menu.visible = open
	if not open:
		match_settings_screen.visible = false
		if item_prices_screen != null:
			item_prices_screen.visible = false
	var local_player := players.get_player(multiplayer.get_unique_id())
	if local_player != null:
		local_player.set("menu_open", open)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED


## Leaves the match and reloads the scene, so nothing of it is left behind the start screen.
## The message says why, if it wasn't the player's choice.
func return_to_main_menu(message: String = "") -> void:
	NetworkSession.next_menu_message = message
	close_backpack()
	close_buy_menu()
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
	if match_director.on_player_joined(peer_id) and players.spawn_player(peer_id, player_name):
		var player := players.get_player(peer_id)
		match_director.register_player(peer_id, int(player.get("team_id")))
	match_director.send_match_state_to(peer_id)
	refresh_scoreboard()


func get_player_name(peer_id: int) -> String:
	return player_names.get(peer_id, "Player")


## Admin check for match controls. The name is whatever the client sent: see the security note
## in docs/plans/team_deathmatch.md before running a public server.
func is_privileged_player(peer_id: int) -> bool:
	return get_player_name(peer_id) == ADMIN_NAME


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
	# What killed them, for the kill money (the registry read it before the body went).
	var source := players.last_kill_source
	if not player_stats.has(eliminated_peer_id):
		player_stats[eliminated_peer_id] = {"kills": 0, "deaths": 0}
	player_stats[eliminated_peer_id]["deaths"] = int(player_stats[eliminated_peer_id]["deaths"]) + 1
	if killer_peer_id != eliminated_peer_id and player_names.has(killer_peer_id):
		if not player_stats.has(killer_peer_id):
			player_stats[killer_peer_id] = {"kills": 0, "deaths": 0}
		var kill_credit := match_director.get_kill_credit(killer_peer_id, eliminated_peer_id)
		player_stats[killer_peer_id]["kills"] = int(player_stats[killer_peer_id]["kills"]) + kill_credit
		match_director.record_kill(killer_peer_id, eliminated_peer_id, kill_credit, source)
	broadcast_kill(killer_peer_id, eliminated_peer_id)
	refresh_scoreboard()


## Server: puts a kill in everyone's kill feed. Nobody gets the kill for dying by their own hand
## or to something that isn't a player (a bot, the zone).
func broadcast_kill(killer_peer_id: int, eliminated_peer_id: int) -> void:
	var killer_name := ""
	var killer_team := int(Team.Id.NONE)
	if killer_peer_id != eliminated_peer_id and player_names.has(killer_peer_id):
		killer_name = player_names[killer_peer_id]
		killer_team = match_director.get_team_for_player(killer_peer_id)
	var victim_name := get_player_name(eliminated_peer_id)
	var victim_team := match_director.get_team_for_player(eliminated_peer_id)
	if multiplayer.has_multiplayer_peer():
		show_kill.rpc(killer_name, killer_team, victim_name, victim_team)
	else:
		show_kill(killer_name, killer_team, victim_name, victim_team)


@rpc("authority", "call_local", "reliable")
func show_kill(killer_name: String, killer_team: int, victim_name: String, victim_team: int) -> void:
	if kill_feed != null:
		kill_feed.add_kill(killer_name, killer_team, victim_name, victim_team)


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
			"deaths": int(stats.get("deaths", 0)),
			"team": match_director.get_team_for_player(peer_id),
			"alive": players.get_player(peer_id) != null
		})
	entries.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			return str(a.name).to_lower() < str(b.name).to_lower()
	)
	receive_scoreboard.rpc(entries)


@rpc("authority", "call_local", "reliable")
func receive_scoreboard(entries: Array) -> void:
	scoreboard.call("set_entries", entries)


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
	if not match_director.allows_playtest_controls():
		return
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
	if not match_director.allows_playtest_controls():
		return
	respawn_everybody_for_playtest()


func _on_respawn_self_requested() -> void:
	if not match_director.allows_playtest_controls():
		return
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
	if not match_director.allows_playtest_controls():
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
	if not match_director.allows_playtest_controls():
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
	if match_director.is_instant_respawn_state():
		# Timed Deathmatch: the server brings the player straight back, nothing to show.
		var dead_player := players.get_player(multiplayer.get_unique_id())
		if dead_player != null:
			dead_player.call("disable_after_elimination")
		return
	var team_mode := match_director.is_team_mode_state()
	elimination_screen.visible = true
	elimination_serial += 1
	var serial := elimination_serial
	if team_mode:
		elimination_message.text = "You are out until the next round."
		elimination_hint.text = "You will watch your team in a moment."
	else:
		elimination_message.text = "Your operator is out of this match."
		elimination_hint.text = "The round will continue for the remaining players."
		pause_menu.set_self_respawn_visible(true)
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var local_player := players.get_player(multiplayer.get_unique_id())
	var death_position := local_player.global_position if local_player != null else Vector3.ZERO
	if local_player != null:
		local_player.call("disable_after_elimination")
	if team_mode:
		await get_tree().create_timer(SPECTATE_DELAY).timeout
		if serial == elimination_serial and match_director.is_team_mode_state() and not has_local_body():
			elimination_screen.visible = false
			start_spectating(death_position)


## Server: tells every new peer how many players are on. The server list's ServerProbe reads it;
## joining clients ignore it.
func on_peer_connected(peer_id: int) -> void:
	var api := multiplayer as SceneMultiplayer
	if api != null and api.is_server():
		api.send_bytes(ServerProbe.make_status(count_connected_players(), NetworkSession.MAX_REMOTE_PEERS), peer_id)


## Named players only, so not the server list's probes.
func count_connected_players() -> int:
	var count := 0
	for peer_id in player_names:
		if peer_id == 1 or multiplayer.get_peers().has(peer_id):
			count += 1
	return count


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
	update_status(message)
	# A join from the start screen shows its own failures there.
	if DisplayServer.get_name() == "headless" or is_main_menu_open():
		return
	if joined_server:
		# Deferred: the peer is still reporting the failure.
		return_to_main_menu.call_deferred(message)
	else:
		open_main_menu(message)


func on_connected_to_server() -> void:
	startup_join_retries_left = 0
	joined_server = true
	submit_player_name.rpc_id(1, NetworkSession.player_name)
	pause_menu.set_admin_controls_visible(NetworkSession.player_name == ADMIN_NAME)
	update_status("")


# --- Game modes -----------------------------------------------------------------------------------

## Server: turns the sandbox's zone, test extraction point and bots on or off for the active mode.
## The loaded map's root (the scene under World/Map), or null.
func get_map_root() -> Node:
	var holder := get_node_or_null("World/Map")
	if holder == null:
		return null
	for child in holder.get_children():
		if not child.is_queued_for_deletion():
			return child
	return null


## A node of the loaded map, by its path in the map scene (e.g. "Terrain3D"), or null.
func get_map_node(path: NodePath) -> Node:
	var map := get_map_root()
	return map.get_node_or_null(path) if map != null else null


## Every peer: puts map_id's scene under World/Map in place of the map there, unless it is
## loaded already. The server also clears what was left on the old map: ground loot and bots.
## Returns true when the map changed.
func load_map(map_id: String) -> bool:
	map_id = MapCatalog.sanitize(map_id)
	if map_id == current_map_id and get_map_root() != null:
		return false
	var scene := load(MapCatalog.get_scene_path(map_id)) as PackedScene
	var holder := get_node_or_null("World/Map")
	if scene == null or holder == null:
		push_error("Can't load map %s" % map_id)
		return false
	for child in holder.get_children():
		holder.remove_child(child)
		child.queue_free()
	var map := scene.instantiate()
	# Like _enter_tree: the terrain needs a detail target before it enters the tree.
	var terrain := map.get_node_or_null("Terrain3D")
	if terrain != null:
		terrain.set("clipmap_target", self)
	holder.add_child(map)
	current_map_id = map_id
	world_environment = get_map_node("WorldEnvironment") as WorldEnvironment
	if multiplayer.has_multiplayer_peer() and multiplayer.is_server():
		clear_map_leftovers()
	return true


## Server: ground loot and bots stood on the old map, so they go with it. The sandbox test loot is
## laid out again on the new one.
func clear_map_leftovers() -> void:
	if loot_service != null:
		var loot: Dictionary = loot_service.get("loot")
		for loot_id: int in loot.keys():
			loot_service.call("remove_loot", loot_id)
	var bot_director := get_node_or_null("World/Bots") as BotDirector
	if bot_director != null:
		for bot_id in bot_director.bots.keys():
			bot_director.remove_bot(bot_id)
	sandbox_loot_spawned = false


func apply_mode_world() -> void:
	if not multiplayer.is_server():
		return
	var zone := get_node_or_null("ZoneController") as ZoneController
	var extraction := get_node_or_null("ExtractionService") as ExtractionService
	if match_director.has_extraction_and_zone():
		if extraction != null:
			extraction.register_point("test_exit", Vector3(0.0, 0.0, -20.0))
		if zone != null:
			if ZONE_ENABLED:
				zone.start_zone(Vector3.ZERO, 50.0, 8.0, 1200.0)
			else:
				zone.stop_zone()
	elif zone != null:
		zone.stop_zone()
	spawn_sandbox_loot()
	if not match_director.allows_bots():
		var bot_director := get_node_or_null("World/Bots") as BotDirector
		if bot_director != null:
			for bot_id in bot_director.bots.keys():
				bot_director.remove_bot(bot_id)


## Server, sandbox only: a row of test items next to the first spawn, to try pickup with.
func spawn_sandbox_loot() -> void:
	if sandbox_loot_spawned or int(match_director.match_state.get("mode", -1)) != MatchSettings.Mode.SANDBOX:
		return
	var markers := players.get_spawn_markers()
	var anchor: Node3D = markers[0] if not markers.is_empty() else null
	if anchor == null:
		return
	sandbox_loot_spawned = true
	var start := anchor.global_position + anchor.global_basis.x * 1.5
	for index in range(SANDBOX_LOOT.size()):
		var entry: Array = SANDBOX_LOOT[index]
		var spot: Vector3 = loot_service.find_ground(start + anchor.global_basis.x * SANDBOX_LOOT_SPACING * index)
		loot_service.spawn_loot(str(entry[0]), int(entry[1]), spot)
	fill_sandbox_crates()


## Server, sandbox only: random loot in the crates that take it, a few test items in every other
## crate, lying on its bottom.
func fill_sandbox_crates() -> void:
	RandomLoot.refill_crates(get_tree())
	for node in get_tree().get_nodes_in_group("loot_crates"):
		var crate := node as LootCrate
		if crate == null or not crate.storage.items.is_empty():
			continue
		var x_cm := 0.0
		for entry: Array in SANDBOX_CRATE_ITEMS:
			var item := SpatialItem.new(ItemInstanceIds.allocate(), str(entry[0]), int(entry[1]))
			var size := item.get_size_cm()
			item.set_transform_cm(Vector2(x_cm + size.x * 0.5 + 1.0, size.y * 0.5), 0.0)
			if crate.storage.add_item(item):
				x_cm += size.x + 1.0


## Server: kills and deaths start again from zero when a match starts.
func reset_player_stats() -> void:
	for peer_id in player_stats:
		player_stats[peer_id] = {"kills": 0, "deaths": 0}


func has_local_body() -> bool:
	return players.get_player(multiplayer.get_unique_id()) != null


func get_local_team_from_state() -> int:
	var roster: Dictionary = match_director.match_state.get("roster", {})
	return int(roster.get(multiplayer.get_unique_id(), Team.Id.NONE))


func start_spectating(from_position: Vector3) -> void:
	if spectator == null:
		return
	spectator.start(get_local_team_from_state(), from_position)
	if not pause_menu_open:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func stop_spectating() -> void:
	if spectator != null:
		spectator.stop()


## Every peer: the server sent a new match state.
func open_buy_menu_when_spawned() -> void:
	for _attempt in range(30):
		if is_buy_menu_open() or open_buy_menu():
			return
		if match_director.get_buy_seconds_left() < 0.0:
			return
		await get_tree().create_timer(0.1).timeout


func _on_match_state_changed(state: Dictionary) -> void:
	load_map(str(state.get("map", MapCatalog.DEFAULT)))
	if main_menu != null:
		main_menu.finish_join()
	match_hud.set_state(state)
	if item_prices_screen != null:
		item_prices_screen.show_prices(state.get("prices", {}))
		item_prices_screen.show_money_settings(state.get("money_settings", {}))
	scoreboard.call("set_match_state", state)
	pause_menu.set_debug_projectiles_shown(bool(state.get("debug_projectiles", false)))
	var team_mode := match_director.is_team_mode_state()
	pause_menu.set_playtest_controls_allowed(not team_mode)
	var sides_swapped := bool(state.get("sides_swapped", false))
	for node in get_tree().get_nodes_in_group(SpawnZone.GROUP):
		var zone := node as SpawnZone
		var shown_team: int = Team.get_opponent(zone.team) if sides_swapped else int(zone.team)
		zone.set_marking(shown_team, team_mode)
	if multiplayer.is_server():
		refresh_scoreboard()
	var round_phase := int(state.get("round_phase", -1))
	if (
		round_phase == TeamDeathmatchMode.RoundPhase.FREEZE
		and last_round_phase != round_phase
		and bool(state.get("economy", false))
	):
		# The new body may arrive a moment after the state; give it a frame or two.
		open_buy_menu_when_spawned.call_deferred()
	last_round_phase = round_phase
	var respawns_now := match_director.is_instant_respawn_state() and Team.is_playable(get_local_team_from_state())
	if (
		not team_mode
		or respawns_now
		or round_phase == TeamDeathmatchMode.RoundPhase.FREEZE
		or round_phase == TeamDeathmatchMode.RoundPhase.WARMUP
	):
		# A new round, no rounds at all, or instant respawns: everyone is (about to be) in their body.
		elimination_serial += 1
		stop_spectating()
		if team_mode or has_local_body():
			elimination_screen.visible = false
		if round_phase == TeamDeathmatchMode.RoundPhase.FREEZE:
			for cloud in get_tree().get_nodes_in_group(SmokeCloud.GROUP):
				cloud.queue_free()
	elif DisplayServer.get_name() != "headless" and spectator != null and not spectator.active:
		# Joined mid-round, or no body for another reason: watch the team until the next round.
		if not has_local_body() and not elimination_screen.visible and player_names_known_locally():
			start_spectating(Vector3.ZERO)


## Client: true once the server knows this peer as a player (it is on the state's roster).
## A dedicated server's own peer never is.
func player_names_known_locally() -> bool:
	var roster: Dictionary = match_director.match_state.get("roster", {})
	return roster.has(multiplayer.get_unique_id())


func open_match_settings() -> void:
	if not is_privileged_player_locally():
		return
	pause_menu.visible = false
	match_settings_screen.visible = true
	send_admin_request(&"match_settings")


func open_item_prices() -> void:
	if not is_privileged_player_locally() or item_prices_screen == null:
		return
	pause_menu.visible = false
	item_prices_screen.show_prices(match_director.match_state.get("prices", {}))
	item_prices_screen.show_money_settings(match_director.match_state.get("money_settings", {}))
	item_prices_screen.visible = true


func is_privileged_player_locally() -> bool:
	return NetworkSession.player_name == ADMIN_NAME


## Sends an admin request to the server, or runs it directly on a listen server's host.
## The server checks the sender again; this check only hides controls.
func send_admin_request(request: StringName, args: Array = []) -> void:
	if multiplayer.is_server():
		var own_peer_id := multiplayer.get_unique_id()
		if is_privileged_player(own_peer_id):
			callv("admin_" + request, [own_peer_id] + args)
	else:
		callv(&"rpc_id", [1, StringName("request_" + request)] + args)


## Server: the peer who sent the current RPC, if they are the admin; 0 otherwise.
func get_admin_sender() -> int:
	if not multiplayer.is_server():
		return 0
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not multiplayer.get_peers().has(sender_id) or not is_privileged_player(sender_id):
		return 0
	return sender_id


@rpc("any_peer", "call_remote", "reliable")
func request_match_settings() -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0:
		admin_match_settings(sender_id)


@rpc("any_peer", "call_remote", "reliable")
func request_apply_match_settings(settings: Dictionary) -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0:
		admin_apply_match_settings(sender_id, settings)


@rpc("any_peer", "call_remote", "reliable")
func request_set_player_team(peer_id: int, team_id: int) -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0:
		admin_set_player_team(sender_id, peer_id, team_id)


@rpc("any_peer", "call_remote", "reliable")
func request_shuffle_teams() -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0:
		admin_shuffle_teams(sender_id)


@rpc("any_peer", "call_remote", "reliable")
func request_set_debug_projectiles(enabled: Variant) -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0 and enabled is bool:
		admin_set_debug_projectiles(sender_id, enabled)


@rpc("any_peer", "call_remote", "reliable")
func request_set_item_price(item_id: Variant, price: Variant) -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0 and item_id is String and price is int:
		admin_set_item_price(sender_id, item_id, price)


@rpc("any_peer", "call_remote", "reliable")
func request_reset_item_prices() -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0:
		admin_reset_item_prices(sender_id)


@rpc("any_peer", "call_remote", "reliable")
func request_set_money_setting(key: Variant, amount: Variant) -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0 and key is String and amount is int:
		admin_set_money_setting(sender_id, key, amount)


@rpc("any_peer", "call_remote", "reliable")
func request_reset_money_settings() -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0:
		admin_reset_money_settings(sender_id)


@rpc("any_peer", "call_remote", "reliable")
func request_end_match() -> void:
	var sender_id := get_admin_sender()
	if sender_id != 0:
		admin_end_match(sender_id)


func admin_match_settings(requester_id: int) -> void:
	send_match_settings_to(requester_id)


func admin_apply_match_settings(requester_id: int, settings: Dictionary) -> void:
	await start_match_with_settings(MatchSettings.from_dict(settings))
	send_match_settings_to(requester_id)


func admin_set_player_team(requester_id: int, peer_id: int, team_id: int) -> void:
	match_director.set_player_team(peer_id, team_id)
	refresh_scoreboard()
	send_match_settings_to(requester_id)


func admin_shuffle_teams(requester_id: int) -> void:
	match_director.shuffle_teams()
	refresh_scoreboard()
	send_match_settings_to(requester_id)


func admin_set_debug_projectiles(requester_id: int, enabled: bool) -> void:
	match_director.set_debug_projectiles(enabled)
	send_match_settings_to(requester_id)


func admin_set_item_price(_requester_id: int, item_id: String, price: int) -> void:
	match_director.set_item_price(item_id, price)


func admin_reset_item_prices(_requester_id: int) -> void:
	match_director.reset_item_prices()


func admin_set_money_setting(_requester_id: int, key: String, amount: int) -> void:
	match_director.set_money_setting(StringName(key), amount)


func admin_reset_money_settings(_requester_id: int) -> void:
	match_director.reset_money_settings()


func admin_end_match(requester_id: int) -> void:
	var settings := MatchSettings.from_dict(match_director.settings.to_dict())
	settings.mode = MatchSettings.Mode.SANDBOX
	await start_match_with_settings(settings)
	send_match_settings_to(requester_id)


## Server: restarts the match with new settings and respawns everyone for it.
func start_match_with_settings(new_settings: MatchSettings) -> void:
	if not multiplayer.is_server():
		return
	match_director.prepare_match(new_settings)
	load_map(new_settings.map)
	apply_mode_world()
	var peer_ids := get_respawnable_peer_ids()
	match_director.start_match(peer_ids)
	match_director.broadcast_match_state()
	refresh_scoreboard()
	if not match_director.has_fixed_teams():
		await respawn_everybody_for_playtest()
		refresh_scoreboard()


func send_match_settings_to(peer_id: int) -> void:
	var roster := build_admin_roster()
	var settings := match_director.settings.to_dict()
	var current_mode := int(match_director.mode.get_mode_id())
	if peer_id == multiplayer.get_unique_id():
		receive_match_settings(settings, roster, current_mode)
	elif multiplayer.get_peers().has(peer_id):
		receive_match_settings.rpc_id(peer_id, settings, roster, current_mode)


func build_admin_roster() -> Array[Dictionary]:
	var roster: Array[Dictionary] = []
	var next_teams := match_director.get_next_teams()
	for peer_id in get_respawnable_peer_ids():
		var team_id := match_director.get_team_for_player(peer_id)
		roster.append({
			"peer_id": peer_id,
			"name": get_player_name(peer_id),
			"team": team_id,
			"next_team": int(next_teams.get(peer_id, team_id)),
		})
	roster.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.name).to_lower() < str(b.name).to_lower())
	return roster


@rpc("authority", "call_remote", "reliable")
func receive_match_settings(settings: Dictionary, roster: Array, current_mode: int) -> void:
	match_settings_screen.show_data(settings, roster, current_mode)


func update_body_part_health_display() -> void:
	var local_player := players.get_player(multiplayer.get_unique_id())
	var health := local_player.get_node_or_null("Health") as HealthComponent if local_player != null else null
	var bleeding := local_player.get_node_or_null("Bleeding") as BleedingComponent if local_player != null else null
	var armor := local_player.get_node_or_null("Armor") as ArmorComponent if local_player != null else null
	body_part_health_display.call("track", health, bleeding, armor)
	if stamina_bar != null:
		stamina_bar.track(local_player.get_node_or_null("Stamina") as StaminaComponent if local_player != null else null)


## The world loses its colour as the local player loses blood. The HUD keeps its own.
func update_screen_saturation(delta: float) -> void:
	if world_environment == null or world_environment.environment == null:
		return
	var local_player := get_local_player()
	var bleeding := local_player.get_node_or_null("Bleeding") as BleedingComponent if local_player != null else null
	var target := bleeding.get_screen_saturation() if bleeding != null else 1.0
	var environment := world_environment.environment
	var saturation := move_toward(environment.adjustment_saturation, target, SATURATION_FADE_SPEED * delta)
	environment.adjustment_enabled = saturation < 1.0
	environment.adjustment_saturation = saturation


func update_status(message: String) -> void:
	if is_instance_valid(status_label):
		status_label.text = message
