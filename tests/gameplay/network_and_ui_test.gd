extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var game_settings: Node = root.get_node("GameSettings")
	var network_session: Node = root.get_node("NetworkSession")

	# GameSettings roundtrip
	var test_section := "_test_unit_settings"
	expect_eq(game_settings.get_setting(test_section, "missing_key", "fallback"), "fallback", "missing setting returns default")
	var save_err: Error = game_settings.set_setting(test_section, "test_key", "test_val")
	expect_eq(save_err, OK, "set_setting saves cleanly")
	expect_eq(game_settings.get_setting(test_section, "test_key", ""), "test_val", "get_setting returns saved value")

	# NetworkSession signals and host/join/close lifecycle
	var conn_events: Array[String] = []
	network_session.peer_connected.connect(func(pid: int) -> void: conn_events.append("join:%d" % pid))
	network_session.peer_disconnected.connect(func(pid: int) -> void: conn_events.append("leave:%d" % pid))
	network_session.connected_to_server.connect(func() -> void: conn_events.append("connected"))
	network_session.connection_failed.connect(func(msg: String) -> void: conn_events.append("fail:%s" % msg))

	network_session.on_peer_connected(42)
	network_session.on_peer_disconnected(42)
	network_session.on_connected_to_server()
	network_session.on_connection_failed()
	network_session.on_server_disconnected()
	expect(conn_events.has("join:42"), "peer_connected signal relayed")
	expect(conn_events.has("leave:42"), "peer_disconnected signal relayed")
	expect(conn_events.has("connected"), "connected_to_server signal relayed")
	expect(conn_events.has("fail:Connection failed."), "connection_failed signal emitted")
	expect(conn_events.has("fail:Server disconnected."), "server_disconnected relays as connection_failed")

	# Host on high test port, check is_server, then close_session
	var hosted_port := -1
	for port in range(34560, 34575):
		if network_session.host(port) == OK:
			hosted_port = port
			break
	expect(hosted_port > 0, "NetworkSession.host succeeds on available test UDP port")
	expect(network_session.is_server(), "is_server returns true while hosting")
	network_session.close_session()
	expect(network_session.peer == null, "close_session clears peer")
	network_session.disconnect_peer(999) # safe no-op when not hosting

	# Join creates client peer, then close_peer resets
	expect_eq(network_session.join("127.0.0.1", 34560), OK, "join initializes client ENet peer")
	expect(not network_session.is_server(), "is_server is false while client")
	network_session.close_peer()
	expect(network_session.peer == null, "close_peer clears client peer")

	# ConnectionScreen UI state transitions
	var screen_scene: PackedScene = load("res://scenes/ui/connection_screen.tscn")
	var screen: CanvasLayer = screen_scene.instantiate() as CanvasLayer
	root.add_child(screen)
	await process_frame

	screen.address_field.text = "   "
	screen.join_server()
	expect_eq(screen.status_label.text, "Enter a server IP address or hostname.", "empty address prompts user")
	expect(not screen.join_button.disabled, "button stays enabled on empty address")

	screen.on_address_submitted("127.0.0.1")
	expect(screen.join_button.disabled, "join_button disables while connecting")
	network_session.close_peer()

	screen.on_connected_to_server()
	expect(not screen.visible, "connected hides ConnectionScreen")
	expect(not screen.join_button.disabled, "connected re-enables join_button")

	screen.on_connection_failed("Timeout")
	expect(screen.visible, "connection_failed shows ConnectionScreen")
	expect_eq(screen.status_label.text, "Timeout", "connection_failed displays message")
	screen.free()

	# GameRoot helper methods (using isolated fixture node with game_root.gd)
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var fixture: RefCounted = world_fixture_script.create(self, false)
	var game_root_script: GDScript = load("res://scripts/game/game_root.gd")
	fixture.game_root.set_script(game_root_script)
	fixture.game_root.players = fixture.players
	fixture.game_root.match_director = fixture.match_director
	var hud_label := Label.new()
	fixture.game_root.status_label = hud_label
	fixture.game_root.add_child(hud_label)
	var mock_screen := CanvasLayer.new()
	fixture.game_root.connection_screen = mock_screen
	fixture.game_root.add_child(mock_screen)
	var scoreboard: CanvasLayer = (load("res://scenes/ui/scoreboard.tscn") as PackedScene).instantiate()
	fixture.game_root.scoreboard = scoreboard
	fixture.game_root.add_child(scoreboard)
	var pause_menu: CanvasLayer = (load("res://scenes/ui/pause_menu.tscn") as PackedScene).instantiate()
	fixture.game_root.pause_menu = pause_menu
	fixture.game_root.add_child(pause_menu)
	await process_frame

	# Bots no longer spawn at match start: players call them in from the warehouse keypad.
	fixture.game_root.start_server_game()
	expect(fixture.extraction_service.points.has("test_exit"), "start_server_game registers test_exit")
	expect_eq(fixture.bots.bots.size(), 0, "start_server_game spawns no bots")
	expect_eq(fixture.game_root.get_join_address_from_args(), "", "get_join_address_from_args returns empty when unset")

	# A joining client is spawned once the server has their name.
	fixture.game_root.add_server_player_named(5, "Five")
	expect(fixture.players.get_player(5) != null, "add_server_player_named spawns player")
	expect_eq(fixture.game_root.get_player_name(5), "Five", "the server remembers the player's name")
	expect_eq(fixture.match_director.get_team_for_player(5), 0, "GameRoot registers spawned player in MatchDirector")
	expect(fixture.game_root.player_stats.has(5), "a joining player starts with a stats entry")

	# Names from unknown peers are ignored (a direct call has sender 0).
	fixture.game_root.submit_player_name("Intruder")
	expect_eq(fixture.game_root.player_names.size(), 1, "submit_player_name ignores unknown senders")

	var previous_address: String = network_session.server_address
	network_session.server_address = "5.222.67.134"
	fixture.game_root.on_connected_to_server()
	expect_eq(hud_label.text, "", "the top-left status is cleared once connected (the scoreboard shows the server)")
	network_session.server_address = previous_address

	fixture.game_root.on_connection_failed("Lost host")
	expect(hud_label.text.begins_with("Lost host"), "on_connection_failed updates HUD")

	fixture.game_root.on_peer_disconnected(5)
	expect(fixture.players.get_player(5) == null, "on_peer_disconnected removes player")
	expect_eq(fixture.match_director.get_team_for_player(5), -1, "on_peer_disconnected unregisters player")
	expect(not fixture.game_root.player_names.has(5), "on_peer_disconnected forgets the player's name")

	fixture.dispose()
	return true
