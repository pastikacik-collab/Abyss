class_name HotbarUI
extends CanvasLayer
## Bottom-of-screen hotbar showing the guns the local player has equipped and the quick items
## (grenades, medical) in their backpack, each with its number key. Empty slots are left out and the
## one in hand is highlighted. Also shows the held gun's ammo or grenades left.

const SLOT_SIZE := Vector2(96.0, 64.0)
const BACKGROUND_COLOR := Color(0.08, 0.08, 0.08, 0.75)
const BORDER_COLOR := Color(0.35, 0.35, 0.35, 0.9)
const SELECTED_BORDER_COLOR := Color(0.95, 0.8, 0.35, 1.0)

@onready var slot_row: HBoxContainer = $Bottom/Slots

var hotbar: ItemContainer
var backpack: SpatialContainer
var slot_panels: Array[PanelContainer] = []
var item_labels: Array[Label] = []
## One per ItemContainer.QUICK_ITEMS entry.
var quick_panels: Array[PanelContainer] = []
var quick_labels: Array[Label] = []
var ammo_label: Label


func _ready() -> void:
	ammo_label = Label.new()
	ammo_label.name = "Ammo"
	ammo_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	ammo_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	ammo_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	# Left of the health figure in the corner, above the hotbar.
	ammo_label.offset_left = -380.0
	ammo_label.offset_top = -140.0
	ammo_label.offset_right = -180.0
	ammo_label.offset_bottom = -100.0
	ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ammo_label.add_theme_font_size_override("font_size", 22)
	ammo_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ammo_label)


## "rounds in the gun / rounds carried" for the held gun; "" hides it.
func set_ammo_text(text: String) -> void:
	if ammo_label != null and ammo_label.text != text:
		ammo_label.text = text


static func get_held_text(held: Equippable) -> String:
	if held is GrenadeThrower:
		return get_slot_text(held.item.id, (held as GrenadeThrower).get_slot_count())
	return get_ammo_text(held as Firearm)


static func get_ammo_text(firearm: Firearm) -> String:
	if firearm == null or firearm.mechanism == null:
		return ""
	var text := "%d / %d" % [firearm.mechanism.get_round_count(), firearm.get_reserve()]
	return text + "  reloading" if firearm.mechanism.is_reloading() else text


func bind_hotbar(new_hotbar: ItemContainer, new_backpack: SpatialContainer = null) -> void:
	if new_hotbar == hotbar and new_backpack == backpack:
		return
	if is_instance_valid(hotbar):
		hotbar.slots_changed.disconnect(_on_slots_changed)
		hotbar.selected_slot_changed.disconnect(_on_selected_slot_changed)
	if is_instance_valid(backpack):
		backpack.layout_changed.disconnect(refresh)
	hotbar = new_hotbar
	backpack = new_backpack
	if is_instance_valid(backpack):
		backpack.layout_changed.connect(refresh)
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
	quick_panels.clear()
	quick_labels.clear()
	visible = is_instance_valid(hotbar)
	if not visible:
		return
	for index in range(hotbar.hotbar_size):
		add_panel(index + 1, slot_panels, item_labels)
	for index in range(ItemContainer.QUICK_ITEMS.size()):
		add_panel(hotbar.hotbar_size + index + 1, quick_panels, quick_labels)
	refresh()


func add_panel(number: int, panels: Array[PanelContainer], labels: Array[Label]) -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = SLOT_SIZE
	var content := VBoxContainer.new()
	var number_label := Label.new()
	number_label.text = str(number)
	number_label.add_theme_font_size_override("font_size", 12)
	number_label.modulate = Color(1.0, 1.0, 1.0, 0.6)
	var item_label := Label.new()
	item_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	item_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(number_label)
	content.add_child(item_label)
	panel.add_child(content)
	slot_row.add_child(panel)
	panels.append(panel)
	labels.append(item_label)


func refresh() -> void:
	if not is_instance_valid(hotbar):
		return
	for index in range(slot_panels.size()):
		slot_panels[index].visible = not hotbar.get_slot_item(index).is_empty()
		item_labels[index].text = get_slot_text(hotbar.get_slot_item(index), hotbar.get_slot_count(index))
		slot_panels[index].add_theme_stylebox_override(
			"panel", create_slot_style(index == hotbar.selected_slot)
		)
	for index in range(quick_panels.size()):
		var item_id := ItemContainer.QUICK_ITEMS[index]
		var count := backpack.count_item(item_id) if is_instance_valid(backpack) else 0
		quick_panels[index].visible = count > 0
		quick_labels[index].text = get_slot_text(item_id, count)
		quick_panels[index].add_theme_stylebox_override(
			"panel", create_slot_style(ItemContainer.QUICK_SLOT_BASE + index == hotbar.selected_slot)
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
