class_name KillFeed
extends CanvasLayer
## Top right: who killed whom, each name in its team's pen colour, on a small paper tag. The newest
## kill is at the bottom; a kill stays a few seconds, and only the last few are shown.

const SHOW_SECONDS := 6.0
const MAX_ENTRIES := 5
const FONT_SIZE := 17
const SEPARATOR := "›"
const MARGIN := 20.0
## Distance from the top edge of the screen.
const TOP := 20.0

var entries: VBoxContainer


func _ready() -> void:
	layer = 5
	entries = VBoxContainer.new()
	entries.name = "Entries"
	entries.alignment = BoxContainer.ALIGNMENT_BEGIN
	entries.add_theme_constant_override("separation", 6)
	entries.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	entries.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	entries.offset_right = -MARGIN
	entries.offset_left = -MARGIN
	entries.offset_top = TOP
	entries.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(entries)


## killer_name "" when nobody gets the kill (a bot, the zone, a fall, their own grenade): then only
## the one who died is shown.
func add_kill(killer_name: String, killer_team: int, victim_name: String, victim_team: int) -> void:
	var entry := PanelContainer.new()
	entry.name = "Kill"
	entry.mouse_filter = Control.MOUSE_FILTER_IGNORE
	entry.size_flags_horizontal = Control.SIZE_SHRINK_END
	entry.add_theme_stylebox_override("panel", FieldKit.create_hud_paper_style(FieldKit.PAPER_TAG, 12.0, 4.0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	entry.add_child(row)
	if not killer_name.is_empty():
		row.add_child(create_name(killer_name, killer_team, "Killer"))
		var separator := create_name(SEPARATOR, Team.Id.NONE, "Separator")
		row.add_child(separator)
	row.add_child(create_name(victim_name, victim_team, "Victim"))
	entries.add_child(entry)
	while entries.get_child_count() > MAX_ENTRIES:
		var oldest := entries.get_child(0)
		entries.remove_child(oldest)
		oldest.queue_free()
	if is_inside_tree():
		get_tree().create_timer(SHOW_SECONDS).timeout.connect(remove_entry.bind(entry))


func remove_entry(entry: Control) -> void:
	if is_instance_valid(entry) and entry.get_parent() == entries:
		entries.remove_child(entry)
		entry.queue_free()


func clear() -> void:
	for entry in entries.get_children():
		entries.remove_child(entry)
		entry.queue_free()


## How many kills are on screen.
func get_entry_count() -> int:
	return entries.get_child_count()


static func create_name(text: String, team_id: int, node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_override("font", FieldKit.FONT_TITLE)
	label.add_theme_font_size_override("font_size", FONT_SIZE)
	label.add_theme_color_override("font_color", FieldKit.get_pen_color(team_id))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label
