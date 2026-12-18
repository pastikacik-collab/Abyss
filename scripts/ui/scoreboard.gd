extends CanvasLayer
## Scoreboard shown while Tab is held.

@onready var rows: VBoxContainer = $Center/Panel/Margin/Content/Rows


func set_entries(entries: Array) -> void:
	for child in rows.get_children():
		child.queue_free()
	for entry in entries:
		var row := HBoxContainer.new()
		var player_label := Label.new()
		player_label.text = str(entry.get("name", "Player"))
		player_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var kills_label := Label.new()
		kills_label.text = str(entry.get("kills", 0))
		kills_label.custom_minimum_size.x = 64
		kills_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var deaths_label := Label.new()
		deaths_label.text = str(entry.get("deaths", 0))
		deaths_label.custom_minimum_size.x = 64
		deaths_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(player_label)
		row.add_child(kills_label)
		row.add_child(deaths_label)
		rows.add_child(row)
