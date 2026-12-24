extends CanvasLayer
## In-game menu controls and master volume. The admin's tools sit on a separate Admin page.

signal continue_requested
signal disconnect_requested
signal respawn_all_requested
signal respawn_self_requested
signal randomize_spawns_requested
signal match_settings_requested
signal item_prices_requested
## Applied at once for everyone; the server checks the request comes from the admin.
signal debug_projectiles_toggled(enabled: bool)

@onready var volume_slider: HSlider = $Center/Panel/Margin/Content/VolumeSlider
@onready var volume_label: Label = $Center/Panel/Margin/Content/VolumeLabel
@onready var main_panel: PanelContainer = $Center/Panel
@onready var admin_panel: PanelContainer = $Center/AdminPanel
@onready var admin_button: Button = $Center/Panel/Margin/Content/AdminButton
@onready var respawn_all_button: Button = $Center/AdminPanel/Margin/Content/RespawnAllButton
@onready var respawn_self_button: Button = $Center/AdminPanel/Margin/Content/RespawnSelfButton
@onready var random_spawns_button: Button = $Center/AdminPanel/Margin/Content/RandomSpawnsButton
@onready var match_settings_button: Button = $Center/AdminPanel/Margin/Content/MatchSettingsButton
@onready var match_controls_label: Label = $Center/AdminPanel/Margin/Content/MatchControlsLabel
@onready var debug_trails_check: PaperCheckBox = $Center/AdminPanel/Margin/Content/DebugTrailsCheck

var admin_controls_allowed: bool = false
var self_respawn_available: bool = false
## False in team modes, where the sandbox's respawn and teleport tools would break the rounds.
var playtest_controls_allowed: bool = true
## Admin page: opens the item prices screen. Built in code, under the match settings button.
var item_prices_button: Button


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	refresh_volume()
	volume_slider.value_changed.connect(_on_volume_changed)
	$Center/Panel/Margin/Content/ContinueButton.pressed.connect(_on_continue_pressed)
	$Center/Panel/Margin/Content/DisconnectButton.pressed.connect(_on_disconnect_pressed)
	$Center/Panel/Margin/Content/QuitButton.pressed.connect(_on_quit_pressed)
	admin_button.pressed.connect(show_admin_page)
	$Center/AdminPanel/Margin/Content/BackButton.pressed.connect(show_main_page)
	respawn_all_button.pressed.connect(func() -> void: respawn_all_requested.emit())
	respawn_self_button.pressed.connect(func() -> void: respawn_self_requested.emit())
	random_spawns_button.pressed.connect(func() -> void: randomize_spawns_requested.emit())
	match_settings_button.pressed.connect(func() -> void: match_settings_requested.emit())
	item_prices_button = Button.new()
	item_prices_button.name = "ItemPricesButton"
	item_prices_button.text = "Prices and money"
	item_prices_button.custom_minimum_size = Vector2(0.0, 36.0)
	item_prices_button.pressed.connect(func() -> void: item_prices_requested.emit())
	match_settings_button.add_sibling(item_prices_button)
	put_on_paper()
	debug_trails_check.toggled.connect(func(enabled: bool) -> void: debug_projectiles_toggled.emit(enabled))
	# Every time the menu opens it starts on the main page.
	visibility_changed.connect(func() -> void:
		if visible:
			refresh_volume()
			show_main_page())
	set_match_controls_visible(false)
	GameSettings.apply_master_volume()


func put_on_paper() -> void:
	FieldKit.style_sheet(main_panel, FieldKit.PAPER_SHEET, Vector2(12.0, 4.0))
	FieldKit.style_sheet(admin_panel, FieldKit.PAPER_PAGE, Vector2(12.0, 8.0))
	for title: Label in [$Center/Panel/Margin/Content/Title, $Center/AdminPanel/Margin/Content/Title]:
		title.add_theme_font_override("font", FieldKit.FONT_TITLE)
	FieldKit.style_heading($Center/Panel/Margin/Content/ControlsTitle, FieldKit.COLOR_INK)
	FieldKit.style_heading(match_controls_label, FieldKit.COLOR_INK)
	for content: Node in [$Center/Panel/Margin/Content, $Center/AdminPanel/Margin/Content]:
		for child in content.get_children():
			if child is Button and not child is CheckBox:
				FieldKit.style_paper_button(child, child.name == &"ContinueButton")


func set_match_controls_visible(visible_p: bool) -> void:
	set_admin_controls_visible(visible_p)


func set_admin_controls_visible(visible_p: bool) -> void:
	admin_controls_allowed = visible_p
	refresh_admin_controls()


func set_playtest_controls_allowed(allowed: bool) -> void:
	playtest_controls_allowed = allowed
	refresh_admin_controls()


func set_self_respawn_visible(visible_p: bool) -> void:
	self_respawn_available = visible_p
	refresh_admin_controls()


## Shows the server's current setting without sending a request back.
func set_debug_projectiles_shown(enabled: bool) -> void:
	debug_trails_check.set_pressed_no_signal(enabled)


func show_admin_page() -> void:
	if not admin_controls_allowed:
		return
	main_panel.visible = false
	admin_panel.visible = true


func show_main_page() -> void:
	admin_panel.visible = false
	main_panel.visible = true


func is_admin_page_open() -> bool:
	return admin_panel.visible


func refresh_admin_controls() -> void:
	var playtest_visible: bool = admin_controls_allowed and playtest_controls_allowed
	admin_button.visible = admin_controls_allowed
	if not admin_controls_allowed and admin_panel.visible:
		show_main_page()
	match_settings_button.visible = admin_controls_allowed
	if item_prices_button != null:
		item_prices_button.visible = admin_controls_allowed
	debug_trails_check.visible = admin_controls_allowed
	match_controls_label.visible = playtest_visible
	respawn_all_button.visible = playtest_visible
	respawn_self_button.visible = playtest_visible and self_respawn_available
	random_spawns_button.visible = playtest_visible


## Shows the saved volume; the start screen's settings change the same one.
func refresh_volume() -> void:
	volume_slider.set_value_no_signal(GameSettings.get_master_volume())
	volume_label.text = "Master volume: %d%%" % roundi(volume_slider.value)


func _on_volume_changed(value: float) -> void:
	GameSettings.set_master_volume(value)
	refresh_volume()


func _on_continue_pressed() -> void:
	continue_requested.emit()


func _on_disconnect_pressed() -> void:
	disconnect_requested.emit()


func _on_quit_pressed() -> void:
	NetworkSession.close_session()
	get_tree().quit()
