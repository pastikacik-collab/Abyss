extends "res://tests/test_case.gd"
## The start screen: when launch arguments skip it, its pages, and joining from the server list.

## Loaded while running: these scripts name autoloads, which don't exist yet when a test compiles.
var game_root_script: GDScript
var menu_script: GDScript

var network_session: Node
var game_settings: Node


func run_tests() -> Variant:
	network_session = root.get_node("NetworkSession")
	game_settings = root.get_node("GameSettings")
	game_root_script = load("res://scripts/game/game_root.gd")
	menu_script = load("res://scripts/ui/main_menu.gd")
	# The menu saves the player's real settings; put them back afterwards.
	var settings_path: String = game_settings.SETTINGS_PATH
	var had_settings := FileAccess.file_exists(settings_path)
	var saved_settings := FileAccess.get_file_as_bytes(settings_path) if had_settings else PackedByteArray()

	test_startup_choice()
	await test_pages_and_settings()
	await test_joining()
	await test_server_probe()
	await test_body_preview()

	network_session.close_session()
	if had_settings:
		var file := FileAccess.open(settings_path, FileAccess.WRITE)
		file.store_buffer(saved_settings)
		file.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(settings_path))
	return true


func test_startup_choice() -> void:
	var startup: Dictionary = game_root_script.Startup
	expect_eq(choose([], false), startup.MENU, "a client with no arguments shows the menu")
	expect_eq(choose(["--name=Tester"], false), startup.MENU, "a name alone does not skip it")
	expect_eq(choose(["--join="], false), startup.MENU, "nor does an empty address")
	expect_eq(choose(["--join=127.0.0.1"], false), startup.JOIN, "--join skips the menu")
	expect_eq(choose(["--name=Tester", "--join=127.0.0.1", "--join-delay=2", "--port=2456"], false), startup.JOIN, "also among other arguments")
	expect_eq(choose(["--join=127.0.0.1"], false, true), startup.MENU, "leaving a match shows the menu, though --join is still there")
	expect_eq(choose([], true), startup.HOST, "a headless server hosts")
	expect_eq(choose(["--port=2456", "--mode=tdm"], true), startup.HOST, "with its arguments too")
	expect_eq(choose([], true, true), startup.HOST, "and never shows the menu")
	expect_eq(game_root_script.find_join_address(["--join= 10.0.0.1 "]), "10.0.0.1", "the join address is read from the argument")


func choose(arguments: Array, headless: bool, returning: bool = false) -> int:
	return game_root_script.choose_startup(PackedStringArray(arguments), headless, returning)


func open_menu(message: String = "") -> CanvasLayer:
	var menu: CanvasLayer = menu_script.new()
	root.add_child(menu)
	menu.open(message)
	await process_frame
	return menu


func test_pages_and_settings() -> void:
	game_settings.config.set_value("player", "name", "Saved")
	network_session.player_name = network_session.DEFAULT_PLAYER_NAME
	var menu: CanvasLayer = await open_menu()
	expect(menu.visible, "the menu opens")
	expect(menu.pages[menu_script.Page.HOME].visible, "on its start page")
	expect_eq(menu.name_field.text, "Saved", "with the name from last time")
	expect_eq(menu.photo_caption.text, "Saved", "also under the photo")

	menu.play_button.pressed.emit()
	expect(menu.pages[menu_script.Page.SERVERS].visible, "Play shows the servers")
	expect(not menu.pages[menu_script.Page.HOME].visible, "instead of the start page")
	expect_eq(menu.server_buttons.size(), menu_script.SERVERS.size(), "one entry per server")
	expect(menu.server_buttons[0].text.contains("5.222.67.134:2456"), "the entry shows the address and port")
	expect(menu.server_probes[0].active, "its ping and players are checked while the list shows")
	menu.go_back()
	expect(not menu.server_probes[0].active, "but not on other pages")
	expect(menu.pages[menu_script.Page.HOME].visible, "Back returns to the start page")

	menu.settings_button.pressed.emit()
	expect(menu.pages[menu_script.Page.SETTINGS].visible, "Settings shows the settings")
	menu.volume_slider.value = 30.0
	expect_near(game_settings.get_master_volume(), 30.0, 0.01, "the volume is kept")
	expect_near(AudioServer.get_bus_volume_linear(AudioServer.get_bus_index("Master")), 0.3, 0.01, "and applied")
	menu.sensitivity_slider.value = 2.0
	expect_near(game_settings.get_mouse_sensitivity(), 2.0, 0.01, "the mouse sensitivity is kept")
	menu.fullscreen_check.button_pressed = true
	expect(game_settings.is_fullscreen(), "fullscreen is kept")

	var pause_menu: CanvasLayer = (load("res://scenes/ui/pause_menu.tscn") as PackedScene).instantiate()
	root.add_child(pause_menu)
	expect_near(pause_menu.volume_slider.value, 30.0, 0.01, "the pause menu starts at the same volume")
	pause_menu.volume_slider.value = 60.0
	expect_near(game_settings.get_master_volume(), 60.0, 0.01, "and changes the same setting")
	pause_menu.free()
	menu.free()

	network_session.player_name = "FromArgument"
	var named_menu: CanvasLayer = await open_menu("Server disconnected.")
	expect_eq(named_menu.name_field.text, "FromArgument", "a --name= argument beats the saved name")
	expect(named_menu.pages[menu_script.Page.SERVERS].visible, "a message opens the server list")
	expect_eq(named_menu.status_label.text, "Server disconnected.", "and is shown there")
	named_menu.free()


func test_joining() -> void:
	var menu: CanvasLayer = await open_menu()
	menu.show_page(menu_script.Page.SERVERS)
	menu.name_field.text = "  "
	menu.join_server("127.0.0.1")
	expect(not menu.joining, "joining needs a name")

	menu.name_field.text = "Tester"
	menu.join_server("127.0.0.1")
	expect(menu.joining, "clicking a server starts joining")
	expect_eq(network_session.player_name, "Tester", "under the entered name")
	expect_eq(network_session.server_address, "127.0.0.1", "at that address")
	expect(not menu.server_probes[0].active, "the checks stop meanwhile")
	expect(menu.server_buttons[0].disabled, "the list is locked meanwhile")

	menu.join_deadline_msec = 0
	menu._process(0.0)
	expect(not menu.joining, "a join without an answer is given up")
	expect(network_session.peer == null, "its connection is closed")
	expect(menu.pages[menu_script.Page.SERVERS].visible, "back on the server list")
	expect_eq(menu.status_label.text, "No answer from 127.0.0.1.", "with a message")
	expect(not menu.server_buttons[0].disabled, "and the server can be clicked again")

	menu.join_server("127.0.0.1")
	network_session.on_connection_failed()
	await process_frame
	expect(not menu.joining, "a refused join ends too")
	expect(menu.status_label.text.contains("Connection failed."), "with its reason")

	menu.join_server("127.0.0.1")
	menu.go_back()
	expect(not menu.joining and network_session.peer == null, "Back gives up the join")

	menu.show_page(menu_script.Page.SERVERS)
	menu.join_server("127.0.0.1")
	menu.finish_join()
	expect(menu.visible, "the menu stays until the server is reached")
	menu._on_connected_to_server()
	expect(menu.visible, "and until the match arrives")
	menu.join_deadline_msec = 0
	menu._process(0.0)
	expect(menu.status_label.text.contains("different version"), "a server that never sends the match is reported")

	menu.join_server("127.0.0.1")
	menu._on_connected_to_server()
	menu.finish_join()
	expect(not menu.visible, "the match arriving closes the menu")
	expect(menu.body_preview == null, "and its 3D body")
	menu.free()
	network_session.close_session()


func test_server_probe() -> void:
	var port := 34580
	while network_session.host(port) != OK and port < 34595:
		port += 1
	var api := get_multiplayer() as SceneMultiplayer
	var send_status := func(peer_id: int) -> void: api.send_bytes(ServerProbe.make_status(3, 30), peer_id)
	network_session.peer_connected.connect(send_status)
	var probe := ServerProbe.new()
	probe.address = "127.0.0.1"
	probe.port = port
	root.add_child(probe)
	expect_eq(probe.get_text(), "Checking…", "nothing is claimed before the first answer")
	probe.start()
	await wait_for_check(probe)
	expect_eq(probe.state, ServerProbe.State.ONLINE, "a running server is online")
	expect(probe.ping_msec >= 0 and probe.ping_msec < 1000, "with a measured ping")
	expect_eq([probe.player_count, probe.max_players], [3, 30], "and the players the server reported")
	expect(probe.get_text().ends_with("ms\n3/30 players"), "both are shown")
	expect(probe.peer == null, "the connection is closed again")

	network_session.peer_connected.disconnect(send_status)
	probe.next_check_msec = 0
	await wait_for_check(probe)
	expect(probe.get_text().ends_with("Players: ?"), "a server that sends no count shows only its ping")

	network_session.close_session()
	probe.next_check_msec = 0
	probe.begin_check()
	probe.phase_started_usec -= int(ServerProbe.CONNECT_TIMEOUT_SECONDS * 1000000.0)
	probe.poll_check()
	expect_eq(probe.get_text(), "No answer", "a server that is down says so")
	expect(not probe.read_status("xABYSS_STATUSnot json".to_utf8_buffer()), "a broken status is ignored")
	probe.free()


func wait_for_check(probe: ServerProbe) -> void:
	var done: Array[bool] = [false]
	probe.updated.connect(func() -> void: done[0] = true, CONNECT_ONE_SHOT)
	var deadline := Time.get_ticks_msec() + 6000
	while not done[0] and Time.get_ticks_msec() < deadline:
		await process_frame


func test_body_preview() -> void:
	var body: Node3D = load("res://scripts/ui/menu_body_preview.gd").create_body()
	expect_eq(body.find_children("*", "Area3D", true, false).size(), 0, "the menu body has no hitboxes")
	expect_eq(body.find_children("*", "Camera3D", true, false).size(), 0, "nor the player's camera")
	expect(body.get_node_or_null("Armature/Skeleton3D/left_hand_bone/Weapon/Model") != null, "it holds a gun")
	body.free()
