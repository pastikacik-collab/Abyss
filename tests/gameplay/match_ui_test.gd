extends "res://tests/test_case.gd"
## Match HUD, team scoreboard, admin settings screen, pause menu, spectator camera, and the real
## game scene switching between Sandbox and Team Deathmatch through the admin path.


func run_tests() -> Variant:
	await test_match_hud()
	await test_scoreboard()
	await test_settings_screen()
	await test_pause_menu()
	await test_spectator_camera()
	await test_game_scene_mode_switch()
	return true


func tdm_state(round_phase: int, extra: Dictionary = {}) -> Dictionary:
	var state := {
		"mode": MatchSettings.Mode.TEAM_DEATHMATCH,
		"round_phase": round_phase,
		"round": 4,
		"round_limit": 15,
		"rounds_to_win": 8,
		"scores": [3, 1],
		"seconds_left": 7.2,
		"round_winner": Team.Id.NONE,
		"match_winner": Team.Id.NONE,
		"half_time": false,
		"sides_swapped": false,
		"roster": {},
	}
	state.merge(extra, true)
	return state


func test_match_hud() -> void:
	var director := MatchDirector.new()
	root.add_child(director)
	var hud: MatchHud = (load("res://scenes/ui/match_hud.tscn") as PackedScene).instantiate()
	root.add_child(hud)
	hud.bind_director(director)
	expect(not hud.slip.get_theme_stylebox("panel") is StyleBoxTexture, "the scores have no paper behind them")
	expect(not hud.money_label.get_theme_stylebox("normal") is StyleBoxTexture, "nor has the money")
	await process_frame

	director.receive_match_state(tdm_state(TeamDeathmatchMode.RoundPhase.FREEZE))
	hud.set_state(director.match_state)
	expect(hud.visible, "the HUD shows in Team Deathmatch")
	expect_eq(hud.red_score.text, "3", "Red's round score")
	expect_eq(hud.blue_score.text, "1", "Blue's round score")
	expect_eq(hud.banner.text, "8", "the freeze countdown rounds up")
	expect_eq(hud.clock.text, "0:08", "the clock shows the freeze time left")
	expect(hud.round_label.text.begins_with("Round 4 / 15"), "the round number")

	director.receive_match_state(tdm_state(TeamDeathmatchMode.RoundPhase.LIVE, {"seconds_left": 83.2}))
	hud.set_state(director.match_state)
	expect_eq(hud.banner.text, "GO", "GO shows when the round goes live")
	expect_eq(hud.clock.text, "1:24", "the round clock")

	hud.set_state(tdm_state(TeamDeathmatchMode.RoundPhase.ROUND_END, {"round_winner": Team.Id.BLUE, "half_time": true}))
	expect_eq(hud.banner.text, "BLUE WINS THE ROUND", "the round result")
	expect_eq(hud.sub_banner.text, "HALF TIME: SWITCHING SIDES", "the half time notice")
	hud.set_state(tdm_state(TeamDeathmatchMode.RoundPhase.ROUND_END))
	expect_eq(hud.banner.text, "DRAW: NOBODY SCORES", "a drawn round")
	hud.set_state(tdm_state(TeamDeathmatchMode.RoundPhase.MATCH_END, {"match_winner": Team.Id.RED}))
	expect_eq(hud.banner.text, "RED WINS THE MATCH", "the match result")
	hud.set_state(tdm_state(TeamDeathmatchMode.RoundPhase.WARMUP))
	expect_eq(hud.banner.text, "WARMUP", "the warmup notice")

	hud.set_spectating("Ana")
	expect(hud.spectating.text.begins_with("Spectating Ana"), "who is being watched")
	hud.set_spectating("")
	expect_eq(hud.spectating.text, "", "nothing while not spectating")

	hud.set_state({"mode": MatchSettings.Mode.SANDBOX})
	expect(not hud.visible, "the HUD hides in the sandbox")
	expect_eq(MatchHud.format_clock(0.0), "0:00", "a finished clock")
	expect_eq(MatchHud.format_clock(600.0), "10:00", "ten minutes")
	hud.free()
	director.free()


func test_scoreboard() -> void:
	var scoreboard: CanvasLayer = (load("res://scenes/ui/scoreboard.tscn") as PackedScene).instantiate()
	root.add_child(scoreboard)
	var scoreboard_script: GDScript = scoreboard.get_script()
	expect_eq(scoreboard_script.format_connection("5.222.67.134", 42), "Connected to 5.222.67.134   Ping: 42 ms", "the scoreboard shows server and ping")
	expect_eq(scoreboard_script.format_connection("5.222.67.134", -1), "Connected to 5.222.67.134   Ping: --", "an unknown ping shows as --")
	expect_eq(scoreboard_script.format_connection("", -1), "Not connected to a server", "no server joined")
	expect(scoreboard.get_node_or_null("Center/Panel/Margin/Content/Connection") is Label, "the scoreboard has a connection line")
	expect_eq(int(root.get_node("NetworkSession").call("get_ping_msec")), -1, "no ping without a server connection")
	await process_frame
	var entries := [
		{"peer_id": 10, "name": "Ana", "kills": 1, "deaths": 0, "team": Team.Id.RED, "alive": true},
		{"peer_id": 11, "name": "Bo", "kills": 4, "deaths": 1, "team": Team.Id.RED, "alive": false},
		{"peer_id": 12, "name": "Cy", "kills": 2, "deaths": 2, "team": Team.Id.BLUE, "alive": true},
		{"peer_id": 13, "name": "Di", "kills": 0, "deaths": 0, "team": Team.Id.NONE, "alive": false},
	]
	scoreboard.set_entries(entries)
	var rows: VBoxContainer = scoreboard.rows
	expect_eq(rows.get_child_count(), 4, "sandbox: one row per player")

	scoreboard.set_match_state(tdm_state(TeamDeathmatchMode.RoundPhase.LIVE))
	expect_eq(scoreboard.title.text, "RED 3  :  1 BLUE", "the title is the round score")
	expect(not scoreboard.header.visible, "the sandbox header hides")
	var columns: HBoxContainer = rows.get_child(1)
	expect_eq(columns.get_child_count(), 2, "a Red and a Blue column")
	var red_column: VBoxContainer = columns.get_child(0)
	# Title, header row, then players sorted by kills.
	expect_eq(red_column.get_child_count(), 4, "Red has its two players")
	var first_red: HBoxContainer = red_column.get_child(2)
	expect_eq((first_red.get_child(0) as Label).text, "Bo  (dead)", "most kills first, dead players marked")
	var blue_column: VBoxContainer = columns.get_child(1)
	expect_eq(blue_column.get_child_count(), 3, "Blue has its one player")
	var spectators: Label = rows.get_child(rows.get_child_count() - 1)
	expect_eq(spectators.text, "Spectating: Di", "spectators are listed under the teams")
	scoreboard.free()


func test_settings_screen() -> void:
	var screen: MatchSettingsScreen = (load("res://scenes/ui/match_settings_screen.tscn") as PackedScene).instantiate()
	root.add_child(screen)
	await process_frame
	var settings := MatchSettings.from_dict({
		"mode": MatchSettings.Mode.TEAM_DEATHMATCH,
		"rounds_to_win": 5,
		"round_limit": 9,
		"round_seconds": 90,
		"freeze_seconds": 4,
		"friendly_fire": false,
	}).to_dict()
	var roster := [
		{"peer_id": 10, "name": "Ana", "team": Team.Id.RED, "next_team": Team.Id.RED},
		{"peer_id": 11, "name": "Bo", "team": Team.Id.RED, "next_team": Team.Id.BLUE},
	]
	screen.show_data(settings, roster, MatchSettings.Mode.TEAM_DEATHMATCH)
	expect_eq(screen.read_settings(), settings, "the form gives back what it was shown")
	expect_eq(screen.roster_rows.get_child_count(), 2, "one row per player")
	var bo_row: HBoxContainer = screen.roster_rows.get_child(1)
	expect_eq((bo_row.get_child(0) as Label).text, "Bo  → Blue", "a pending move shows")
	var moves: Array = []
	screen.team_change_requested.connect(func(peer_id: int, team_id: int) -> void: moves.append([peer_id, team_id]))
	(bo_row.get_child(1) as Button).pressed.emit()
	expect_eq(moves, [[11, Team.Id.RED]], "the Red button asks to move the player")
	expect((bo_row.get_child(2) as Button).disabled, "the team a player is going to can't be picked again")

	screen.spin_boxes["rounds_to_win"].value = 10
	expect_eq(int(screen.spin_boxes["round_limit"].min_value), 19, "the round limit leaves room to win")
	var starts: Array = []
	screen.start_requested.connect(func(new_settings: Dictionary) -> void: starts.append(new_settings))
	screen.mode_option.select(screen.mode_option.get_item_index(MatchSettings.Mode.SANDBOX))
	screen.refresh_enabled()
	expect(not screen.spin_boxes["round_seconds"].editable, "round options lock in the sandbox")
	screen.start_requested.emit(screen.read_settings())
	expect_eq(int(starts[0].mode), MatchSettings.Mode.SANDBOX, "start sends the chosen mode")

	screen.show_data({"mode": MatchSettings.Mode.TIMED_DEATHMATCH, "debug_projectiles": true}, roster, MatchSettings.Mode.TIMED_DEATHMATCH)
	expect(screen.spin_boxes["match_minutes"].editable, "Timed Deathmatch has a match time")
	expect(not screen.spin_boxes["round_seconds"].editable, "but no round options")
	expect(bool(screen.read_settings().debug_projectiles), "a restart keeps debug trails as the server has them")

	screen.show_data(settings, roster, MatchSettings.Mode.SANDBOX)
	expect_eq((screen.roster_rows.get_child(0) as HBoxContainer).get_child_count(), 1, "no team buttons before a team match")
	screen.free()


func test_pause_menu() -> void:
	var menu: CanvasLayer = (load("res://scenes/ui/pause_menu.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	await process_frame
	menu.set_admin_controls_visible(true)
	expect(menu.admin_button.visible, "the admin sees the Admin button")
	expect(not menu.is_admin_page_open(), "the menu opens on the main page")
	menu.admin_button.pressed.emit()
	expect(menu.is_admin_page_open(), "Admin opens the admin page")
	expect(not menu.main_panel.visible, "the main page hides behind it")
	menu.visible = false
	menu.visible = true
	expect(not menu.is_admin_page_open(), "reopening the menu goes back to the main page")
	expect(menu.match_settings_button.visible, "the admin sees Match settings")
	var debug_toggles: Array = []
	menu.debug_projectiles_toggled.connect(func(enabled: bool) -> void: debug_toggles.append(enabled))
	expect(menu.debug_trails_check.visible, "and the debug trails toggle on the admin page")
	menu.debug_trails_check.button_pressed = true
	expect_eq(debug_toggles, [true], "ticking debug trails asks for them at once")
	menu.set_debug_projectiles_shown(false)
	expect(not menu.debug_trails_check.button_pressed, "the toggle follows the server's setting")
	expect_eq(debug_toggles, [true], "without sending another request")
	expect(menu.respawn_all_button.visible, "and the sandbox tools")
	menu.set_playtest_controls_allowed(false)
	expect(menu.match_settings_button.visible, "Match settings stays in a team match")
	expect(not menu.respawn_all_button.visible, "the sandbox tools hide in a team match")
	expect(not menu.random_spawns_button.visible, "random spawns too")
	menu.show_admin_page()
	menu.set_admin_controls_visible(false)
	expect(not menu.match_settings_button.visible, "other players don't see Match settings")
	expect(not menu.admin_button.visible, "or the Admin button")
	expect(not menu.is_admin_page_open(), "losing admin closes the admin page")
	menu.show_admin_page()
	expect(not menu.is_admin_page_open(), "a non-admin can't open the admin page")
	menu.free()


func test_spectator_camera() -> void:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	var director: MatchDirector = fixture.match_director
	director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH)
	director.start_match()
	var registry: PlayerRegistry = fixture.players
	# Joining order: 1 Red (the local peer), 20 Blue, 30 Red, 40 Blue, 50 Red.
	for peer_id in [1, 20, 30, 40, 50]:
		registry.spawn_player(peer_id)
	var camera := SpectatorCamera.new()
	camera.registry = registry
	fixture.game_root.add_child(camera)
	expect(camera.find_children("*", "Camera3D", true, false).is_empty(), "an idle spectator has no camera to steal the view with")

	# Regression: the view stays on the local player's camera when another player spawns.
	var local_view := Camera3D.new()
	local_view.name = "LocalView"
	fixture.game_root.add_child(local_view)
	local_view.make_current()
	registry.spawn_player(60)
	await process_frame
	expect(root.get_camera_3d() == local_view, "another player spawning does not take the view")
	var scene_camera: Camera3D = (load("res://scenes/player/player.tscn") as PackedScene).instantiate().get_node("View/Camera3D")
	expect(not scene_camera.current, "player bodies start with their camera off")
	scene_camera.get_owner().free()
	registry.remove_player(60)
	var watched: Array[String] = []
	camera.target_changed.connect(func(player_name: String) -> void: watched.append(player_name))

	camera.start(Team.Id.RED)
	var targets := camera.get_spectate_targets()
	expect_eq(targets.size(), 2, "Red watches its two other players, not itself or Blue")
	expect_eq(int(camera.target.get("peer_id")), 30, "the lowest peer id first")
	expect(camera.camera.current, "the spectator camera takes over the view")
	camera.cycle(1)
	expect_eq(int(camera.target.get("peer_id")), 50, "left click: the next teammate")
	camera.cycle(1)
	expect_eq(int(camera.target.get("peer_id")), 30, "and it wraps around")
	camera.cycle(-1)
	expect_eq(int(camera.target.get("peer_id")), 50, "right click: the previous one")

	registry.remove_player(50)
	expect_eq(camera.get_spectate_targets().size(), 1, "a teammate who died or left drops out")
	camera.retarget_at_msec = 1
	camera._process(0.016)
	expect_eq(int(camera.target.get("peer_id")), 30, "after the pause the camera moves to the next teammate")

	camera.stop()
	expect(not camera.active, "stop ends spectating")
	expect(camera.camera == null, "and removes its camera")
	expect_eq(watched.back(), "", "nobody is watched any more")
	camera.start(Team.Id.NONE)
	expect_eq(camera.get_spectate_targets().size(), 3, "a spectator can watch both teams")
	camera.stop()
	fixture.dispose()


## The real map and GameRoot: the admin switches to Team Deathmatch and back.
func test_game_scene_mode_switch() -> void:
	var game_root: Node3D = (load("res://scenes/game/game_root.tscn") as PackedScene).instantiate()
	root.add_child(game_root)
	await process_frame
	await process_frame
	var director: MatchDirector = game_root.match_director
	game_root.pause_menu.set_admin_controls_visible(true)
	expect(director.mode is SandboxMode, "the server starts in the sandbox")
	expect(game_root.pause_menu.random_spawns_button.visible, "the admin has the sandbox tools")
	var zones := get_nodes_in_group(SpawnZone.GROUP)
	expect_eq(zones.size(), 2, "the map has two spawn zones")
	var red_zone: SpawnZone = game_root.get_node("World/Map/Zakopy/SpawnZones/RedSpawn")
	var blue_zone: SpawnZone = game_root.get_node("World/Map/Zakopy/SpawnZones/BlueSpawn")
	expect_eq(red_zone.team, Team.Id.RED, "RedSpawn is Red's")
	expect_eq(blue_zone.team, Team.Id.BLUE, "BlueSpawn is Blue's")
	expect_eq(red_zone.get_spawn_markers().size(), 5, "five spawn points for Red")
	expect_eq(blue_zone.get_spawn_markers().size(), 5, "five for Blue")

	# A request straight from a non-admin (no sender) changes nothing.
	game_root.request_apply_match_settings({"mode": MatchSettings.Mode.TEAM_DEATHMATCH})
	expect(director.mode is SandboxMode, "a non-admin request is ignored")

	await game_root.admin_apply_match_settings(1, {"mode": MatchSettings.Mode.TEAM_DEATHMATCH, "freeze_seconds": 3})
	expect(director.mode is TeamDeathmatchMode, "the admin starts Team Deathmatch")
	expect_eq(director.settings.freeze_seconds, 3, "with the admin's settings")
	expect(game_root.match_hud.visible, "the match HUD shows")
	expect(not game_root.pause_menu.random_spawns_button.visible, "the sandbox tools are gone")
	var zone: ZoneController = game_root.get_node("ZoneController")
	expect_near(zone.current_radius, 1000.0, 0.01, "the shrinking zone is off")
	expect_eq(game_root.match_settings_screen.mode_option.get_selected_id(), MatchSettings.Mode.TEAM_DEATHMATCH, "the admin's screen shows the new settings")

	# Debug bullet trails: off by default, switched on for everyone without a restart.
	expect(not director.is_debug_projectiles_on(), "debug trails start off")
	game_root.request_set_debug_projectiles(true)
	expect(not director.is_debug_projectiles_on(), "a non-admin can't turn debug trails on")
	var round_before: int = int(director.match_state.get("round", 0))
	game_root.admin_set_debug_projectiles(1, true)
	expect(director.is_debug_projectiles_on(), "the admin turns debug trails on")
	expect(bool(director.match_state.debug_projectiles), "every peer is told in the match state")
	expect_eq(int(director.match_state.get("round", 0)), round_before, "the match keeps going")
	expect(MatchSettings.from_dict(director.settings.to_dict()).debug_projectiles, "the setting survives the settings round trip")
	game_root.admin_set_debug_projectiles(1, false)
	expect(not director.is_debug_projectiles_on(), "and off again")

	var projectiles: ProjectileService = game_root.get_node("World/ProjectileService")
	var trail := projectiles.create_debug_trail(Vector3.ZERO)
	projectiles.extend_debug_trail(trail, Vector3(0.0, 0.0, -5.0))
	projectiles.extend_debug_trail(trail, Vector3(0.0, -0.1, -10.0))
	expect_eq((trail.get_meta("points") as PackedVector3Array).size(), 3, "a trail keeps every point the bullet passed")
	expect_eq((trail.mesh as ImmediateMesh).get_surface_count(), 1, "and draws them as one red line")
	expect((trail.material_override as StandardMaterial3D).albedo_color == ProjectileService.DEBUG_COLOR, "the trail is red")
	var sphere := projectiles.create_debug_impact_sphere(Vector3(1.0, 2.0, 3.0))
	expect(sphere.global_position.is_equal_approx(Vector3(1.0, 2.0, 3.0)) and is_equal_approx((sphere.mesh as SphereMesh).radius, ProjectileService.DEBUG_SPHERE_RADIUS), "a small sphere marks the impact")
	trail.free()
	sphere.free()

	game_root.add_server_player_named(10, "Ten")
	var mode := director.mode as TeamDeathmatchMode
	expect_eq(director.get_team_for_player(10), Team.Id.RED, "a joining player is put on a team")
	expect_eq(mode.round_phase, TeamDeathmatchMode.RoundPhase.WARMUP, "one player: warmup")
	var ten: CharacterBody3D = game_root.players.get_player(10)
	expect(ten != null and red_zone.contains_point(ten.global_position), "and spawns in the Red zone on the real map")

	# The kill feed: everyone sees who killed whom, in team colours (a headless test has no feed
	# of its own, so it gets one).
	var feed := KillFeed.new()
	game_root.add_child(feed)
	game_root.kill_feed = feed
	game_root.add_server_player_named(12, "Twelve")
	var twelve_team := director.get_team_for_player(12)
	game_root.broadcast_kill(10, 12)
	expect_eq(feed.get_entry_count(), 1, "a kill shows in the feed")
	var row := feed.entries.get_child(0).get_child(0)
	expect_eq((row.get_node("Killer") as Label).text, "Ten", "with the killer's name")
	expect_eq((row.get_node("Killer") as Label).get_theme_color("font_color"), FieldKit.get_hud_color(Team.Id.RED), "in Red's colour")
	expect_eq((row.get_node("Victim") as Label).text, "Twelve", "and who died")
	expect_eq((row.get_node("Victim") as Label).get_theme_color("font_color"), FieldKit.get_hud_color(twelve_team), "in their team's colour")
	game_root.broadcast_kill(12, 12)
	expect(feed.entries.get_child(1).get_child(0).get_node_or_null("Killer") == null, "nobody gets the kill for their own death")
	game_root.broadcast_kill(0, 10)
	expect(feed.entries.get_child(2).get_child(0).get_node_or_null("Killer") == null, "nor for a bot's")
	feed.clear()

	await game_root.admin_end_match(1)
	expect(director.mode is SandboxMode, "End match goes back to the sandbox")
	expect(not game_root.match_hud.visible, "the match HUD hides")
	expect(game_root.pause_menu.random_spawns_button.visible, "the sandbox tools are back for the admin")
	expect_eq(zone.final_radius, 1000.0, "the sandbox does not start the shrinking zone (it is switched off)")

	# The admin picks another map: every peer swaps it in, and players spawn on it.
	expect_eq(game_root.current_map_id, "zakopy", "the game starts on Zákopy")
	await game_root.admin_apply_match_settings(1, {"mode": MatchSettings.Mode.TEAM_DEATHMATCH, "map": "mapa2"})
	await process_frame
	expect_eq(game_root.current_map_id, "mapa2", "the admin switches to mapa2")
	expect_eq(director.match_state.get("map"), "mapa2", "and tells every peer")
	expect(game_root.get_node_or_null("World/Map/Mapa2") != null, "mapa2 is loaded under World/Map")
	expect(game_root.get_node_or_null("World/Map/Zakopy") == null, "in place of Zákopy")
	expect(game_root.interaction_service.keypad == null, "mapa2 has no warehouse keypad")
	expect_eq(get_nodes_in_group(SpawnZone.GROUP).size(), 2, "only mapa2's spawn zones are left")
	var mapa2_red: SpawnZone = game_root.get_node("World/Map/Mapa2/SpawnZones/RedSpawn")
	var mapa2_blue: SpawnZone = game_root.get_node("World/Map/Mapa2/SpawnZones/BlueSpawn")
	game_root.add_server_player_named(11, "Eleven")
	var eleven: CharacterBody3D = game_root.players.get_player(11)
	expect(eleven != null and (mapa2_red.contains_point(eleven.global_position) or mapa2_blue.contains_point(eleven.global_position)), "a joining player spawns in a team zone of mapa2")
	game_root.load_map("mapa2")
	expect(game_root.get_node_or_null("World/Map/Mapa2") != null, "loading the map that is loaded keeps it")
	game_root._on_match_state_changed(director.match_state)
	expect_eq(game_root.current_map_id, "mapa2", "a match state for the same map changes nothing")
	await game_root.admin_end_match(1)
	expect_eq(game_root.current_map_id, "mapa2", "End match stays on the map")
	await game_root.admin_apply_match_settings(1, {"mode": MatchSettings.Mode.SANDBOX, "map": "zakopy"})
	await process_frame
	expect(game_root.get_node_or_null("World/Map/Zakopy/Warehouse/keypad") != null, "and back to Zákopy, warehouse and all")
	expect(game_root.interaction_service.keypad != null, "its keypad works again")
	game_root.queue_free()
	await process_frame
	root.get_node("NetworkSession").call("close_session")
