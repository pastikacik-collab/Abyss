class_name MainMenu
extends CanvasLayer
## The start screen: Play, Settings and Quit on the left, the player's body on the right.
## Play lists the servers; clicking one joins it. Built in code by GameRoot, only on a client that
## has nothing to do from its launch arguments (see GameRoot.choose_startup).

enum Page { HOME, SERVERS, SETTINGS }

## Servers on the list: a display name and an address. All use NetworkSession.DEFAULT_PORT.
const SERVERS: Array[Dictionary] = [
	{"name": "Hetzner-1-Alpha", "address": "5.222.67.134"},
]
## A join that takes longer than this is given up.
const JOIN_TIMEOUT_SECONDS := 10.0
const MAX_NAME_LENGTH := 24
const MENU_WIDTH := 340.0
const COLOR_BACKGROUND := Color(0.03, 0.045, 0.065)
const COLOR_BACKGROUND_LIT := Color(0.1, 0.15, 0.18)
const COLOR_ACCENT := Color(0.18, 0.75, 0.68)
const COLOR_BUTTON := Color(0.09, 0.12, 0.16)
const COLOR_HINT := Color(0.68, 0.75, 0.82)
const COLOR_ERROR := Color(1.0, 0.55, 0.45)

var page: Page = Page.HOME
var pages: Dictionary[Page, VBoxContainer] = {}
var play_button: Button
var settings_button: Button
var quit_button: Button
var server_buttons: Array[Button] = []
## Ping and players of each server, in the order of server_buttons; they run while the list shows.
var server_probes: Array[ServerProbe] = []
var name_field: LineEdit
var status_label: Label
var volume_label: Label
var volume_slider: HSlider
var sensitivity_label: Label
var sensitivity_slider: HSlider
var fullscreen_check: CheckButton
## Holds the 3D body; only there while the menu is open.
var body_slot: Control
var body_preview: MenuBodyPreview

## True from clicking a server until the match shows up or the join fails.
var joining: bool = false
## The transport is up, but the server has not sent the match yet.
var transport_connected: bool = false
var joining_address: String = ""
var join_deadline_msec: int = 0


func _ready() -> void:
	layer = 50
	visible = false
	build()
	NetworkSession.connected_to_server.connect(_on_connected_to_server)
	NetworkSession.connection_failed.connect(_on_connection_failed)


func _process(_delta: float) -> void:
	if joining and Time.get_ticks_msec() >= join_deadline_msec:
		time_out_join()


func _input(event: InputEvent) -> void:
	if visible and page != Page.HOME and event.is_action_pressed("ui_cancel"):
		go_back()
		get_viewport().set_input_as_handled()


## Shows the start page, or the server list with a message (why the last connection ended).
func open(message: String = "") -> void:
	if NetworkSession.player_name == NetworkSession.DEFAULT_PLAYER_NAME:
		# No --name= argument: use the name from last time.
		NetworkSession.player_name = str(GameSettings.get_setting("player", "name", NetworkSession.DEFAULT_PLAYER_NAME))
	name_field.text = NetworkSession.player_name
	GameSettings.apply_window_mode()
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if body_preview == null:
		body_preview = MenuBodyPreview.new()
		body_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
		body_slot.add_child(body_preview)
	if message.is_empty():
		show_page(Page.HOME)
	else:
		show_page(Page.SERVERS)
		show_status(message, true)


func close() -> void:
	joining = false
	visible = false
	refresh_probes()
	if body_preview != null:
		body_preview.queue_free()
		body_preview = null


func show_page(new_page: Page) -> void:
	page = new_page
	for key in pages:
		pages[key].visible = key == page
	refresh_probes()
	match page:
		Page.HOME:
			play_button.grab_focus()
		Page.SERVERS:
			show_status("")
			server_buttons[0].grab_focus()
		Page.SETTINGS:
			refresh_settings()
			volume_slider.grab_focus()


## Back to the start page. Gives up a join in progress.
func go_back() -> void:
	if joining:
		set_joining(false)
		NetworkSession.close_session()
	show_page(Page.HOME)


# --- Joining --------------------------------------------------------------------------------------

func join_server(address: String) -> void:
	if joining:
		return
	var entered_name := name_field.text.strip_edges()
	if entered_name.is_empty():
		show_status("Enter a player name.", true)
		name_field.grab_focus()
		return
	if entered_name != NetworkSession.player_name:
		NetworkSession.player_name = entered_name
		GameSettings.set_setting("player", "name", entered_name)
	joining_address = address
	transport_connected = false
	join_deadline_msec = Time.get_ticks_msec() + int(JOIN_TIMEOUT_SECONDS * 1000.0)
	set_joining(true)
	show_status("Connecting to %s…" % address)
	# An address that can't be used at all fails right here, through connection_failed.
	NetworkSession.join(address)


## GameRoot: the server sent the match, so the join is complete.
func finish_join() -> void:
	if joining and transport_connected:
		set_joining(false)
		close()


func time_out_join() -> void:
	var message := "No answer from %s." % joining_address
	if transport_connected:
		message = "%s answered but did not let you into the match. It may run a different version of the game." % joining_address
	fail_join(message)


func fail_join(message: String) -> void:
	set_joining(false)
	NetworkSession.close_session()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	show_page(Page.SERVERS)
	show_status(message, true)


## Servers are only checked while the list is on screen and no join is under way.
func refresh_probes() -> void:
	for probe in server_probes:
		if visible and page == Page.SERVERS and not joining:
			probe.start()
		else:
			probe.stop()


func set_joining(value: bool) -> void:
	joining = value
	refresh_probes()
	for button in server_buttons:
		button.disabled = value
	name_field.editable = not value


func show_status(message: String, is_error: bool = false) -> void:
	status_label.text = message
	status_label.add_theme_color_override("font_color", COLOR_ERROR if is_error else COLOR_HINT)


func _on_connected_to_server() -> void:
	if joining:
		transport_connected = true
		show_status("Connected. Entering the match…")


func _on_connection_failed(message: String) -> void:
	if not joining:
		return
	# Stop the timeout now; the peer is still reporting this failure, so close it afterwards.
	joining = false
	fail_join.call_deferred("Could not join %s. %s" % [joining_address, message])


# --- Settings -------------------------------------------------------------------------------------

func refresh_settings() -> void:
	volume_slider.set_value_no_signal(GameSettings.get_master_volume())
	sensitivity_slider.set_value_no_signal(GameSettings.get_mouse_sensitivity())
	fullscreen_check.set_pressed_no_signal(GameSettings.is_fullscreen())
	refresh_setting_labels()


func refresh_setting_labels() -> void:
	volume_label.text = "Master volume: %d%%" % roundi(volume_slider.value)
	sensitivity_label.text = "Mouse sensitivity: %.2f" % sensitivity_slider.value


func _on_volume_changed(value: float) -> void:
	GameSettings.set_master_volume(value)
	refresh_setting_labels()


func _on_sensitivity_changed(value: float) -> void:
	GameSettings.set_mouse_sensitivity(value)
	refresh_setting_labels()


func _on_quit_pressed() -> void:
	NetworkSession.close_session()
	get_tree().quit()


# --- Building -------------------------------------------------------------------------------------

func build() -> void:
	var background := TextureRect.new()
	background.texture = make_background_texture()
	background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	# The body takes the screen right of the menu column.
	body_slot = Control.new()
	body_slot.name = "BodySlot"
	body_slot.set_anchors_preset(Control.PRESET_FULL_RECT)
	body_slot.anchor_left = 0.42
	body_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(body_slot)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	margin.add_theme_constant_override("margin_left", 72)
	margin.add_theme_constant_override("margin_top", 48)
	margin.add_theme_constant_override("margin_bottom", 48)
	add_child(margin)
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = MENU_WIDTH
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 28)
	margin.add_child(column)
	column.add_child(make_label("ABYSS", 64, Color.WHITE))

	build_home_page(add_page(column, Page.HOME))
	build_servers_page(add_page(column, Page.SERVERS))
	build_settings_page(add_page(column, Page.SETTINGS))


func build_home_page(content: VBoxContainer) -> void:
	play_button = add_button(content, "Play", show_page.bind(Page.SERVERS))
	settings_button = add_button(content, "Settings", show_page.bind(Page.SETTINGS))
	quit_button = add_button(content, "Quit", _on_quit_pressed)


func build_servers_page(content: VBoxContainer) -> void:
	content.add_child(make_label("Servers", 24, Color.WHITE))
	content.add_child(make_label("Player name", 14, COLOR_HINT))
	name_field = LineEdit.new()
	name_field.name = "PlayerName"
	name_field.max_length = MAX_NAME_LENGTH
	name_field.custom_minimum_size.y = 38.0
	content.add_child(name_field)
	content.add_child(make_label("Click a server to join", 14, COLOR_HINT))
	for server in SERVERS:
		var address := str(server.address)
		var text := "%s\n%s:%d" % [server.name, address, NetworkSession.DEFAULT_PORT]
		var button := add_button(content, text, join_server.bind(address))
		button.custom_minimum_size.y = 68.0
		server_buttons.append(button)
		add_probe(button, address)
	status_label = make_label("", 14, COLOR_HINT)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Room for a long message, so the page doesn't jump when one appears.
	status_label.custom_minimum_size = Vector2(MENU_WIDTH, 64.0)
	content.add_child(status_label)
	add_button(content, "Back", go_back)


## The server's ping and player count, at the right of its entry.
func add_probe(button: Button, address: String) -> void:
	var probe := ServerProbe.new()
	probe.address = address
	probe.port = NetworkSession.DEFAULT_PORT
	var label := make_label(probe.get_text(), 16, COLOR_HINT)
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.offset_right = -18.0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(label)
	probe.updated.connect(func() -> void:
		label.text = probe.get_text()
		label.add_theme_color_override("font_color", COLOR_ERROR if probe.state == ServerProbe.State.OFFLINE else COLOR_HINT))
	add_child(probe)
	server_probes.append(probe)


func build_settings_page(content: VBoxContainer) -> void:
	content.add_child(make_label("Settings", 24, Color.WHITE))
	volume_label = make_label("", 16, COLOR_HINT)
	content.add_child(volume_label)
	volume_slider = add_slider(content, 0.0, 100.0, 1.0)
	volume_slider.value_changed.connect(_on_volume_changed)
	sensitivity_label = make_label("", 16, COLOR_HINT)
	content.add_child(sensitivity_label)
	sensitivity_slider = add_slider(content, GameSettings.MIN_MOUSE_SENSITIVITY, GameSettings.MAX_MOUSE_SENSITIVITY, 0.05)
	sensitivity_slider.value_changed.connect(_on_sensitivity_changed)
	fullscreen_check = CheckButton.new()
	fullscreen_check.text = "Fullscreen"
	fullscreen_check.toggled.connect(GameSettings.set_fullscreen)
	content.add_child(fullscreen_check)
	add_button(content, "Back", go_back)


func add_page(parent: Control, key: Page) -> VBoxContainer:
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	content.visible = false
	parent.add_child(content)
	pages[key] = content
	return content


func add_button(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size.y = 50.0
	button.add_theme_font_size_override("font_size", 20)
	button.add_theme_stylebox_override("normal", make_button_style(COLOR_BUTTON))
	button.add_theme_stylebox_override("disabled", make_button_style(COLOR_BUTTON.darkened(0.3)))
	button.add_theme_stylebox_override("hover", make_button_style(COLOR_BUTTON.lerp(COLOR_ACCENT, 0.35)))
	button.add_theme_stylebox_override("pressed", make_button_style(COLOR_BUTTON.lerp(COLOR_ACCENT, 0.6)))
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


func add_slider(parent: Control, minimum: float, maximum: float, step: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.custom_minimum_size.y = 28.0
	parent.add_child(slider)
	return slider


func make_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func make_button_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(4)
	style.content_margin_left = 18.0
	style.content_margin_right = 18.0
	return style


## Dark, with a soft light behind the body.
func make_background_texture() -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, COLOR_BACKGROUND_LIT)
	gradient.set_color(1, COLOR_BACKGROUND)
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.71, 0.5)
	texture.fill_to = Vector2(1.2, 0.5)
	texture.width = 256
	texture.height = 256
	return texture
