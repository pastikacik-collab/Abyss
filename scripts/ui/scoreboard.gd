extends CanvasLayer
## Scoreboard on a sheet of paper, shown while its key is held. One list in the sandbox; in Team Deathmatch a Red and a
## Blue column under the round score, with dead players greyed out.

const DEAD_COLOR := Color(FieldKit.COLOR_INK, 0.6)
const COLOR_LINE := Color(FieldKit.COLOR_INK, 0.35)
const COLUMN_WIDTH := 64
const CONNECTION_REFRESH_SECONDS := 0.5

@onready var title: Label = $Center/Panel/Margin/Content/Title
@onready var header: HBoxContainer = $Center/Panel/Margin/Content/Header
@onready var rows: VBoxContainer = $Center/Panel/Margin/Content/Rows

var entries: Array = []
var match_state: Dictionary = {}
var connection_label: Label
var connection_refresh_left: float = 0.0


func _ready() -> void:
	FieldKit.style_sheet($Center/Panel, FieldKit.PAPER_SHEET, Vector2(14.0, 6.0))
	title.add_theme_font_override("font", FieldKit.FONT_TITLE)
	header.draw.connect(draw_line_under.bind(header, FieldKit.COLOR_INK, 2.0))
	connection_label = Label.new()
	connection_label.name = "Connection"
	connection_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	connection_label.add_theme_color_override("font_color", DEAD_COLOR)
	$Center/Panel/Margin/Content.add_child(connection_label)
	refresh_connection()


func _process(delta: float) -> void:
	if not visible:
		connection_refresh_left = 0.0
		return
	connection_refresh_left -= delta
	if connection_refresh_left <= 0.0:
		connection_refresh_left = CONNECTION_REFRESH_SECONDS
		refresh_connection()


func refresh_connection() -> void:
	var network_session := get_node_or_null("/root/NetworkSession")
	if network_session == null:
		connection_label.text = ""
		return
	connection_label.text = format_connection(str(network_session.server_address), int(network_session.call("get_ping_msec")))


static func format_connection(address: String, ping_msec: int) -> String:
	if address.is_empty():
		return "Not connected to a server"
	var ping_text := "%d ms" % ping_msec if ping_msec >= 0 else "--"
	return "Connected to %s   Ping: %s" % [address, ping_text]


func set_entries(new_entries: Array) -> void:
	entries = new_entries
	rebuild()


func set_match_state(state: Dictionary) -> void:
	match_state = state
	rebuild()


func is_team_mode() -> bool:
	return MatchSettings.is_team_mode(int(match_state.get("mode", MatchSettings.Mode.SANDBOX)))


func rebuild() -> void:
	if not is_node_ready():
		return
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	header.visible = not is_team_mode()
	if not is_team_mode():
		title.text = "Players"
		for entry in entries:
			rows.add_child(create_row(entry))
		return

	var scores: Array = match_state.get("scores", [0, 0])
	title.text = "RED %d  :  %d BLUE" % [int(scores[0]) if scores.size() > 0 else 0, int(scores[1]) if scores.size() > 1 else 0]
	var round_info := Label.new()
	round_info.text = MatchHud.get_match_info_text(match_state)
	round_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(round_info)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 32)
	rows.add_child(columns)
	var spectators: Array[String] = []
	for team_id in [Team.Id.RED, Team.Id.BLUE]:
		columns.add_child(create_team_column(team_id))
	for entry in entries:
		if not Team.is_playable(int(entry.get("team", Team.Id.NONE))):
			spectators.append(str(entry.get("name", "Player")))
	if not spectators.is_empty():
		var spectator_label := Label.new()
		spectator_label.text = "Spectating: %s" % ", ".join(spectators)
		spectator_label.add_theme_color_override("font_color", DEAD_COLOR)
		rows.add_child(spectator_label)


func create_team_column(team_id: int) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 300
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var team_title := Label.new()
	team_title.text = Team.get_display_name(team_id)
	FieldKit.style_heading(team_title, FieldKit.get_pen_color(team_id))
	team_title.add_theme_font_size_override("font_size", 20)
	column.add_child(team_title)
	column.add_child(create_row({"name": "Player", "kills": "Kills", "deaths": "Deaths", "alive": true}))
	var team_entries: Array = entries.filter(
		func(entry: Dictionary) -> bool: return int(entry.get("team", Team.Id.NONE)) == team_id
	)
	team_entries.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			if int(a.get("kills", 0)) != int(b.get("kills", 0)):
				return int(a.get("kills", 0)) > int(b.get("kills", 0))
			return str(a.get("name", "")).to_lower() < str(b.get("name", "")).to_lower()
	)
	for entry in team_entries:
		column.add_child(create_row(entry))
	return column


func create_row(entry: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	var alive := bool(entry.get("alive", true))
	var player_label := Label.new()
	player_label.text = str(entry.get("name", "Player")) + ("" if alive else "  (dead)")
	player_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var kills_label := Label.new()
	kills_label.text = str(entry.get("kills", 0))
	kills_label.custom_minimum_size.x = COLUMN_WIDTH
	kills_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var deaths_label := Label.new()
	deaths_label.text = str(entry.get("deaths", 0))
	deaths_label.custom_minimum_size.x = COLUMN_WIDTH
	deaths_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for label in [player_label, kills_label, deaths_label]:
		if not alive:
			(label as Label).add_theme_color_override("font_color", DEAD_COLOR)
		row.add_child(label)
	row.draw.connect(draw_line_under.bind(row, COLOR_LINE, 1.0))
	return row


static func draw_line_under(control: Control, color: Color, width: float) -> void:
	control.draw_line(Vector2(0.0, control.size.y), control.size, color, width)
