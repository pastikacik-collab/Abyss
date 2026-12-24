class_name MainMenu
extends CanvasLayer
## The start screen, an open folder on a desk: Play, Settings and Quit on the page on the left, a
## photo of the player's body on the right.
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
const MENU_WIDTH := 346.0
## Everything on the desk is laid out in a space this big, kept in the middle of the screen.
const STAGE_SIZE := Vector2(1152.0, 648.0)
const FOLDER_RECT := Rect2(36.0, 18.0, 1080.0, 612.0)
const PAGE_RECT := Rect2(83.0, 56.0, 432.0, 536.0)
const PHOTO_RECT := Rect2(641.0, 50.0, 423.0, 527.0)
## The picture inside the photo's white border.
const PICTURE_RECT := Rect2(18.0, 18.0, 387.0, 435.0)
const PHOTO_TILT_DEGREES := 2.0
const CLIP_RECT := Rect2(837.0, 22.0, 31.0, 78.0)
const COLOR_PHOTO_PAPER := Color("e6e2d3")

const DESK: Texture2D = preload("res://assets/ui/main_menu/desk.webp")
const FOLDER: Texture2D = preload("res://assets/ui/main_menu/folder.webp")
const PAGE_PAPER: Texture2D = preload("res://assets/ui/main_menu/page.webp")
const PHOTO_BACKGROUND: Texture2D = preload("res://assets/ui/main_menu/photo_background.webp")
const PAPER_CLIP: Texture2D = preload("res://assets/ui/main_menu/paper_clip.svg")
const PHOTO_SHADER: Shader = preload("res://scripts/ui/photo_print.gdshader")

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
var fullscreen_check: PaperCheckBox
## The player's name, written under the photo.
var photo_caption: Label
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
	photo_caption.text = name_field.text
	GameSettings.apply_window_mode()
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if body_preview == null:
		body_preview = MenuBodyPreview.new()
		body_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
		var print_material := ShaderMaterial.new()
		print_material.shader = PHOTO_SHADER
		body_preview.material = print_material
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
	status_label.add_theme_color_override("font_color", FieldKit.COLOR_RED_PEN if is_error else FieldKit.COLOR_INK)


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
	var desk := TextureRect.new()
	desk.texture = DESK
	desk.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	desk.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	desk.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(desk)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var stage := Control.new()
	stage.custom_minimum_size = STAGE_SIZE
	center.add_child(stage)
	add_picture(stage, FOLDER, FOLDER_RECT)
	build_photo(stage)
	add_picture(stage, PAPER_CLIP, CLIP_RECT)

	var sheet := PanelContainer.new()
	sheet.position = PAGE_RECT.position
	sheet.size = PAGE_RECT.size
	sheet.theme = FieldKit.create_form_theme()
	sheet.add_theme_stylebox_override("panel", FieldKit.create_paper_style(PAGE_PAPER, 43.0, 30.0))
	stage.add_child(sheet)
	build_home_page(add_page(sheet, Page.HOME))
	build_servers_page(add_page(sheet, Page.SERVERS))
	build_settings_page(add_page(sheet, Page.SETTINGS))


func add_picture(parent: Control, texture: Texture2D, rect: Rect2) -> TextureRect:
	var picture := FieldKit.create_icon(texture)
	picture.stretch_mode = TextureRect.STRETCH_SCALE
	picture.position = rect.position
	picture.size = rect.size
	parent.add_child(picture)
	return picture


## The photo: a tunnel with the live 3D body in front of it, and the player's name underneath.
func build_photo(stage: Control) -> void:
	var photo := Panel.new()
	photo.position = PHOTO_RECT.position
	photo.size = PHOTO_RECT.size
	photo.pivot_offset = PHOTO_RECT.size * 0.5
	photo.rotation_degrees = PHOTO_TILT_DEGREES
	photo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var paper := StyleBoxFlat.new()
	paper.bg_color = COLOR_PHOTO_PAPER
	# Only rounded boxes get smooth edges, which a tilted one needs.
	paper.set_corner_radius_all(2)
	paper.shadow_color = Color(0.0, 0.0, 0.0, 0.4)
	paper.shadow_size = 8
	paper.shadow_offset = Vector2(0.0, 5.0)
	photo.add_theme_stylebox_override("panel", paper)
	stage.add_child(photo)
	add_picture(photo, PHOTO_BACKGROUND, PICTURE_RECT)
	body_slot = Control.new()
	body_slot.name = "BodySlot"
	body_slot.position = PICTURE_RECT.position
	body_slot.size = PICTURE_RECT.size
	body_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	photo.add_child(body_slot)
	# Covers the jagged edges of the tilted picture with a smooth line of photo paper.
	var frame := Panel.new()
	frame.position = PICTURE_RECT.position - Vector2(3.0, 3.0)
	frame.size = PICTURE_RECT.size + Vector2(6.0, 6.0)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var border := StyleBoxFlat.new()
	border.draw_center = false
	border.border_color = COLOR_PHOTO_PAPER
	border.set_border_width_all(5)
	border.set_corner_radius_all(2)
	frame.add_theme_stylebox_override("panel", border)
	photo.add_child(frame)
	photo_caption = FieldKit.create_ink_label("", 22)
	photo_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	photo_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	photo_caption.clip_text = true
	photo_caption.position = Vector2(PICTURE_RECT.position.x, PICTURE_RECT.end.y)
	photo_caption.size = Vector2(PICTURE_RECT.size.x, PHOTO_RECT.size.y - PICTURE_RECT.end.y)
	photo.add_child(photo_caption)


func build_home_page(content: VBoxContainer) -> void:
	content.add_theme_constant_override("separation", 0)
	content.add_child(FieldKit.create_title("Abyss", 124))
	var line := Panel.new()
	line.custom_minimum_size.y = 44.0
	line.add_theme_stylebox_override("panel", FieldKit.create_line_style(FieldKit.COLOR_INK, 4, 0.0))
	content.add_child(line)
	play_button = add_menu_line(content, "Play", show_page.bind(Page.SERVERS))
	settings_button = add_menu_line(content, "Settings", show_page.bind(Page.SETTINGS))
	quit_button = add_menu_line(content, "Quit", _on_quit_pressed)


func build_servers_page(content: VBoxContainer) -> void:
	content.add_child(FieldKit.create_title("Servers", 40))
	content.add_child(FieldKit.create_ink_label("Player name", 14))
	name_field = LineEdit.new()
	name_field.name = "PlayerName"
	name_field.max_length = MAX_NAME_LENGTH
	name_field.custom_minimum_size.y = 34.0
	name_field.add_theme_font_size_override("font_size", 18)
	name_field.text_changed.connect(func(text: String) -> void: photo_caption.text = text)
	content.add_child(name_field)
	content.add_child(FieldKit.create_heading("Click a server to join"))
	for server in SERVERS:
		var address := str(server.address)
		var text := "%s\n%s:%d" % [server.name, address, NetworkSession.DEFAULT_PORT]
		var button := add_line(content, text, join_server.bind(address), 16)
		button.custom_minimum_size.y = 60.0
		server_buttons.append(button)
		add_probe(button, address)
	status_label = FieldKit.create_ink_label("", 14)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Room for a long message, so the page doesn't jump when one appears.
	status_label.custom_minimum_size = Vector2(MENU_WIDTH, 64.0)
	content.add_child(status_label)
	add_back_button(content)


## The server's ping and player count, at the right of its entry.
func add_probe(button: Button, address: String) -> void:
	var probe := ServerProbe.new()
	probe.address = address
	probe.port = NetworkSession.DEFAULT_PORT
	var label := FieldKit.create_ink_label(probe.get_text(), 14)
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.offset_right = -8.0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(label)
	probe.updated.connect(func() -> void:
		label.text = probe.get_text()
		label.add_theme_color_override("font_color", FieldKit.COLOR_RED_PEN if probe.state == ServerProbe.State.OFFLINE else FieldKit.COLOR_INK))
	add_child(probe)
	server_probes.append(probe)


func build_settings_page(content: VBoxContainer) -> void:
	content.add_child(FieldKit.create_title("Settings", 40))
	volume_label = FieldKit.create_ink_label("", 16)
	content.add_child(volume_label)
	volume_slider = add_slider(content, 0.0, 100.0, 1.0)
	volume_slider.value_changed.connect(_on_volume_changed)
	sensitivity_label = FieldKit.create_ink_label("", 16)
	content.add_child(sensitivity_label)
	sensitivity_slider = add_slider(content, GameSettings.MIN_MOUSE_SENSITIVITY, GameSettings.MAX_MOUSE_SENSITIVITY, 0.05)
	sensitivity_slider.value_changed.connect(_on_sensitivity_changed)
	fullscreen_check = PaperCheckBox.new()
	fullscreen_check.text = "Fullscreen"
	fullscreen_check.toggled.connect(GameSettings.set_fullscreen)
	content.add_child(fullscreen_check)
	add_back_button(content)


func add_page(parent: Control, key: Page) -> VBoxContainer:
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	content.visible = false
	parent.add_child(content)
	pages[key] = content
	return content


## A line on the page to click, with a yellow marker over it while pointed at.
func add_line(parent: Control, text: String, on_pressed: Callable, font_size: int) -> Button:
	var button := Button.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.add_theme_font_size_override("font_size", font_size)
	for state: String in ["normal", "disabled", "focus", "hover", "pressed"]:
		var style := FieldKit.create_line_style(FieldKit.COLOR_INK, 1, 8.0)
		if state == "hover" or state == "focus":
			style.bg_color = Color(FieldKit.COLOR_MARKER, 0.35)
		elif state == "pressed":
			style.bg_color = FieldKit.COLOR_MARKER
		button.add_theme_stylebox_override(state, style)
	for color_name: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(color_name, FieldKit.COLOR_INK)
	button.add_theme_color_override("font_disabled_color", Color(FieldKit.COLOR_INK, FieldKit.DISABLED_ALPHA))
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


## A big line of the start page. Pointing at one moves the keyboard's place there too, so only one
## is ever marked.
func add_menu_line(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button := add_line(parent, text, on_pressed, 30)
	button.add_theme_font_override("font", FieldKit.FONT_TITLE)
	button.custom_minimum_size.y = 60.0
	button.mouse_entered.connect(button.grab_focus)
	return button


func add_back_button(parent: Control) -> void:
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(gap)
	var button := Button.new()
	button.text = "Back"
	button.custom_minimum_size = Vector2(110.0, 34.0)
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	FieldKit.style_paper_button(button)
	button.pressed.connect(go_back)
	parent.add_child(button)


func add_slider(parent: Control, minimum: float, maximum: float, step: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.custom_minimum_size.y = 28.0
	parent.add_child(slider)
	return slider
