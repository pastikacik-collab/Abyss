extends CanvasLayer
## Bottom-of-screen hotbar showing the local player's slots, with the selected slot highlighted.

const SLOT_SIZE := Vector2(96.0, 64.0)
const BACKGROUND_COLOR := Color(0.08, 0.08, 0.08, 0.75)
const BORDER_COLOR := Color(0.35, 0.35, 0.35, 0.9)
const SELECTED_BORDER_COLOR := Color(0.95, 0.8, 0.35, 1.0)

@onready var slot_row: HBoxContainer = $Bottom/Slots

var hotbar: HotbarComponent
var slot_panels: Array[PanelContainer] = []
var item_labels: Array[Label] = []


func bind_hotbar(new_hotbar: HotbarComponent) -> void:
	if new_hotbar == hotbar:
		return
	if is_instance_valid(hotbar):
		hotbar.slots_changed.disconnect(_on_slots_changed)
		hotbar.selected_slot_changed.disconnect(_on_selected_slot_changed)
	hotbar = new_hotbar
	if is_instance_valid(hotbar):
		hotbar.slots_changed.connect(_on_slots_changed)
		hotbar.selected_slot_changed.connect(_on_selected_slot_changed)
	rebuild_slots()


func rebuild_slots() -> void:
	for child in slot_row.get_children():
		slot_row.remove_child(child)
		child.queue_free()
	slot_panels.clear()
	item_labels.clear()
	visible = is_instance_valid(hotbar)
	if not visible:
		return
	for index in range(hotbar.slot_count):
		var panel := PanelContainer.new()
		panel.custom_minimum_size = SLOT_SIZE
		var content := VBoxContainer.new()
		var number_label := Label.new()
		number_label.text = str(index + 1)
		number_label.add_theme_font_size_override("font_size", 12)
		number_label.modulate = Color(1.0, 1.0, 1.0, 0.6)
		var item_label := Label.new()
		item_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		item_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
		content.add_child(number_label)
		content.add_child(item_label)
		panel.add_child(content)
		slot_row.add_child(panel)
		slot_panels.append(panel)
		item_labels.append(item_label)
	refresh()


func refresh() -> void:
	if not is_instance_valid(hotbar):
		return
	for index in range(slot_panels.size()):
		item_labels[index].text = get_slot_text(hotbar.get_slot_item(index), hotbar.get_slot_count(index))
		slot_panels[index].add_theme_stylebox_override(
			"panel", create_slot_style(index == hotbar.selected_slot)
		)


static func get_slot_text(item_id: String, count: int) -> String:
	var display_name := ItemRegistry.get_display_name(item_id)
	if ItemRegistry.is_stackable(item_id):
		return "%s x%d" % [display_name, count]
	return display_name


func create_slot_style(selected: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = BACKGROUND_COLOR
	style.border_color = SELECTED_BORDER_COLOR if selected else BORDER_COLOR
	style.set_border_width_all(3 if selected else 1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(6.0)
	return style


func _on_slots_changed(_slots: Array[String]) -> void:
	refresh()


func _on_selected_slot_changed(_index: int) -> void:
	refresh()
