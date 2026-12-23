class_name MatchSettingsScreen
extends CanvasLayer
## Admin screen for setting up a match: mode, map, round rules and teams. It only sends requests;
## GameRoot checks on the server that they come from the admin. The controls are built in code.

signal start_requested(settings: Dictionary)
signal team_change_requested(peer_id: int, team_id: int)
signal shuffle_requested
signal end_match_requested
signal close_requested

const SPIN_FIELDS: Array[Dictionary] = [
	{"key": "rounds_to_win", "label": "Rounds to win", "min": 1, "max": 30, "step": 1, "suffix": ""},
	{"key": "round_limit", "label": "Round limit", "min": 1, "max": 59, "step": 1, "suffix": ""},
	{"key": "round_seconds", "label": "Round time", "min": 30, "max": 600, "step": 5, "suffix": "s"},
	{"key": "freeze_seconds", "label": "Freeze time", "min": 0, "max": 30, "step": 1, "suffix": "s"},
	{"key": "round_end_seconds", "label": "Round end delay", "min": 2, "max": 15, "step": 1, "suffix": "s"},
	{"key": "match_minutes", "label": "Match time", "min": 1, "max": 60, "step": 1, "suffix": "min"},
]
## Which settings each team mode uses; the rest are greyed out. The sandbox uses none.
const MODE_FIELDS: Dictionary = {
	MatchSettings.Mode.TEAM_DEATHMATCH: [
		"rounds_to_win", "round_limit", "round_seconds", "freeze_seconds", "round_end_seconds",
		"friendly_fire", "team_kill_penalty", "auto_balance", "swap_sides_at_half",
	],
	MatchSettings.Mode.TIMED_DEATHMATCH: [
		"match_minutes", "freeze_seconds", "friendly_fire", "team_kill_penalty", "auto_balance",
	],
}
const CHECK_FIELDS: Array[Dictionary] = [
	{"key": "friendly_fire", "label": "Friendly fire"},
	{"key": "team_kill_penalty", "label": "Team kill costs a kill"},
	{"key": "auto_balance", "label": "Balance teams (each round / at start)"},
	{"key": "swap_sides_at_half", "label": "Swap sides at half time"},
]

var mode_option: OptionButton
## The maps of MapCatalog.MAPS, in that order.
var map_option: OptionButton
var spin_boxes: Dictionary[String, SpinBox] = {}
var check_boxes: Dictionary[String, CheckBox] = {}
var roster_rows: VBoxContainer
var roster_note: Label
## Settings as last received from the server; values this screen has no control for come from here.
var current_settings: Dictionary = {}


func _ready() -> void:
	build()


func build() -> void:
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.0, 0.0, 0.0, 0.55)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(760, 0)
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(margin)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	margin.add_child(content)

	var title := Label.new()
	title.text = "MATCH SETTINGS"
	title.add_theme_font_size_override("font_size", 26)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(title)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 28)
	content.add_child(columns)

	var form := GridContainer.new()
	form.columns = 2
	form.add_theme_constant_override("h_separation", 14)
	form.add_theme_constant_override("v_separation", 8)
	form.custom_minimum_size.x = 340
	columns.add_child(form)
	add_form_label(form, "Mode")
	mode_option = OptionButton.new()
	mode_option.add_item("Sandbox (playtest)", MatchSettings.Mode.SANDBOX)
	mode_option.add_item("Team Deathmatch (rounds)", MatchSettings.Mode.TEAM_DEATHMATCH)
	mode_option.add_item("Timed Deathmatch (respawns)", MatchSettings.Mode.TIMED_DEATHMATCH)
	mode_option.item_selected.connect(func(_index: int) -> void: refresh_enabled())
	form.add_child(mode_option)
	add_form_label(form, "Map")
	map_option = OptionButton.new()
	map_option.name = "MapOption"
	for entry in MapCatalog.MAPS:
		map_option.add_item(str(entry.name))
	form.add_child(map_option)
	for field in SPIN_FIELDS:
		add_form_label(form, str(field.label))
		var spin := SpinBox.new()
		spin.min_value = float(field.min)
		spin.max_value = float(field.max)
		spin.step = float(field.step)
		spin.suffix = str(field.suffix)
		spin.custom_minimum_size.x = 120
		form.add_child(spin)
		spin_boxes[str(field.key)] = spin
	spin_boxes["rounds_to_win"].value_changed.connect(_on_rounds_to_win_changed)
	for field in CHECK_FIELDS:
		add_form_label(form, str(field.label))
		var check := CheckBox.new()
		form.add_child(check)
		check_boxes[str(field.key)] = check

	var team_panel := VBoxContainer.new()
	team_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	team_panel.add_theme_constant_override("separation", 6)
	columns.add_child(team_panel)
	var team_title := Label.new()
	team_title.text = "PLAYERS"
	team_title.add_theme_font_size_override("font_size", 18)
	team_panel.add_child(team_title)
	roster_note = Label.new()
	roster_note.add_theme_color_override("font_color", Color(0.7, 0.72, 0.76, 1.0))
	roster_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	roster_note.custom_minimum_size.x = 340
	team_panel.add_child(roster_note)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(340, 260)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	team_panel.add_child(scroll)
	roster_rows = VBoxContainer.new()
	roster_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(roster_rows)
	var shuffle_button := Button.new()
	shuffle_button.text = "Shuffle teams"
	shuffle_button.pressed.connect(func() -> void: shuffle_requested.emit())
	team_panel.add_child(shuffle_button)

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 12)
	content.add_child(buttons)
	add_button(buttons, "Start / restart match", func() -> void: start_requested.emit(read_settings()))
	add_button(buttons, "End match (back to sandbox)", func() -> void: end_match_requested.emit())
	add_button(buttons, "Close", func() -> void: close_requested.emit())


func add_form_label(parent: Control, text: String) -> void:
	var label := Label.new()
	label.text = text
	parent.add_child(label)


func add_button(parent: Control, text: String, on_pressed: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 40)
	button.pressed.connect(on_pressed)
	parent.add_child(button)


## settings: MatchSettings.to_dict(). roster: [{peer_id, name, team, next_team}].
func show_data(settings: Dictionary, roster: Array, current_mode: int) -> void:
	current_settings = settings.duplicate()
	var selected_mode := int(settings.get("mode", MatchSettings.Mode.SANDBOX))
	mode_option.select(mode_option.get_item_index(selected_mode))
	select_map(str(settings.get("map", MapCatalog.DEFAULT)))
	for key in spin_boxes:
		spin_boxes[key].set_value_no_signal(float(settings.get(key, spin_boxes[key].value)))
	_on_rounds_to_win_changed(spin_boxes["rounds_to_win"].value)
	for key in check_boxes:
		check_boxes[key].set_pressed_no_signal(bool(settings.get(key, false)))
	show_roster(roster, MatchSettings.is_team_mode(current_mode), current_mode)
	refresh_enabled()


func show_roster(roster: Array, has_teams: bool, current_mode: int = MatchSettings.Mode.TEAM_DEATHMATCH) -> void:
	for child in roster_rows.get_children():
		roster_rows.remove_child(child)
		child.queue_free()
	if current_mode == MatchSettings.Mode.TIMED_DEATHMATCH:
		roster_note.text = "Moves apply at once: the player respawns with the new team."
	elif has_teams:
		roster_note.text = "Moves made during a round apply when the next round starts."
	else:
		roster_note.text = "Teams are picked when a team match starts. Start one to move players."
	for entry in roster:
		roster_rows.add_child(create_roster_row(entry, has_teams))


func create_roster_row(entry: Dictionary, has_teams: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	var peer_id := int(entry.get("peer_id", 0))
	var team_id := int(entry.get("team", Team.Id.NONE))
	var next_team := int(entry.get("next_team", team_id))
	var name_label := Label.new()
	name_label.text = str(entry.get("name", "Player"))
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	if has_teams:
		name_label.add_theme_color_override("font_color", Team.get_color(team_id))
		if next_team != team_id:
			name_label.text += "  → %s" % Team.get_display_name(next_team)
	row.add_child(name_label)
	if not has_teams:
		return row
	for choice in [Team.Id.RED, Team.Id.BLUE, Team.Id.NONE]:
		var button := Button.new()
		button.text = "Spec" if choice == Team.Id.NONE else Team.get_display_name(choice)
		button.toggle_mode = true
		button.button_pressed = next_team == choice
		button.disabled = next_team == choice
		button.pressed.connect(func() -> void: team_change_requested.emit(peer_id, choice))
		row.add_child(button)
	return row


func read_settings() -> Dictionary:
	var settings := current_settings.duplicate()
	settings["mode"] = mode_option.get_selected_id()
	settings["map"] = get_selected_map()
	for key in spin_boxes:
		settings[key] = int(spin_boxes[key].value)
	for key in check_boxes:
		settings[key] = check_boxes[key].button_pressed
	return settings


func select_map(map_id: String) -> void:
	for index in range(MapCatalog.MAPS.size()):
		if MapCatalog.MAPS[index].id == MapCatalog.sanitize(map_id):
			map_option.select(index)


func get_selected_map() -> String:
	var index := map_option.selected
	return str(MapCatalog.MAPS[index].id) if index >= 0 and index < MapCatalog.MAPS.size() else MapCatalog.DEFAULT


## Only the options the chosen mode uses can be changed.
func refresh_enabled() -> void:
	var used: Array = MODE_FIELDS.get(mode_option.get_selected_id(), [])
	for key in spin_boxes:
		spin_boxes[key].editable = used.has(key)
	for key in check_boxes:
		check_boxes[key].disabled = not used.has(key)


func _on_rounds_to_win_changed(value: float) -> void:
	var round_limit := spin_boxes["round_limit"]
	round_limit.min_value = maxf(value * 2.0 - 1.0, 1.0)
