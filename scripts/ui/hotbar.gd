class_name HotbarUI
extends CanvasLayer
## Bottom-of-screen hotbar showing the guns the local player has equipped, the knife (always) and
## the quick items (grenades, medical) in their backpack as canvas pouches, each with its number
## key. Empty slots are left out and the one in hand is lighter. Also shows the held gun's ammo or
## grenades left.

const SLOT_SIZE := Vector2(96.0, 64.0)
const POUCH: Texture2D = preload("res://assets/ui/field_kit/pouch.png")
const POUCH_SELECTED: Texture2D = preload("res://assets/ui/field_kit/pouch_selected.png")

@onready var slot_row: HBoxContainer = $Bottom/Slots

var hotbar: ItemContainer
var backpack: SpatialContainer
var slot_panels: Array[PanelContainer] = []
var item_labels: Array[Label] = []
var item_icons: Array[TextureRect] = []
## The knife's pouch, always shown, after the guns (key 4).
var knife_panels: Array[PanelContainer] = []
var knife_labels: Array[Label] = []
var knife_icons: Array[TextureRect] = []
## One per ItemContainer.QUICK_ITEMS entry.
var quick_panels: Array[PanelContainer] = []
var quick_labels: Array[Label] = []
var quick_icons: Array[TextureRect] = []
var ammo_label: Label


func _ready() -> void:
	ammo_label = Label.new()
	ammo_label.name = "Ammo"
	ammo_label.add_theme_font_override("font", FieldKit.FONT_FIGURES)
	ammo_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	ammo_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	ammo_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	# Left of the health figure in the corner, above the hotbar.
	ammo_label.offset_left = -148.0
	ammo_label.offset_top = -100.0
	ammo_label.offset_right = -148.0
	ammo_label.offset_bottom = -100.0
	ammo_label.add_theme_stylebox_override("normal", FieldKit.create_hud_paper_style(FieldKit.PAPER_TAG, 14.0, 4.0))
	ammo_label.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	ammo_label.visible = false
	ammo_label.add_theme_font_size_override("font_size", 22)
	ammo_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ammo_label)


## "rounds in the gun / rounds carried" for the held gun; "" hides it.
func set_ammo_text(text: String) -> void:
	if ammo_label != null and ammo_label.text != text:
		ammo_label.text = text
		ammo_label.visible = not text.is_empty()
		ammo_label.reset_size()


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
	item_icons.clear()
	knife_panels.clear()
	knife_labels.clear()
	knife_icons.clear()
	quick_panels.clear()
	quick_labels.clear()
	quick_icons.clear()
	visible = is_instance_valid(hotbar)
	if not visible:
		return
	for index in range(hotbar.hotbar_size):
		add_panel(index + 1, slot_panels, item_labels, item_icons)
	add_panel(hotbar.hotbar_size + 1, knife_panels, knife_labels, knife_icons)
	for index in range(ItemContainer.QUICK_ITEMS.size()):
		add_panel(hotbar.hotbar_size + index + 2, quick_panels, quick_labels, quick_icons)
	refresh()


func add_panel(number: int, panels: Array[PanelContainer], labels: Array[Label], icons: Array[TextureRect]) -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = SLOT_SIZE
	var icon_space := MarginContainer.new()
	icon_space.add_theme_constant_override("margin_left", 12)
	icon_space.add_theme_constant_override("margin_bottom", 14)
	var icon := FieldKit.create_icon()
	icon_space.add_child(icon)
	panel.add_child(icon_space)
	var number_label := Label.new()
	number_label.text = str(number)
	FieldKit.style_light_text(number_label, 13)
	number_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	panel.add_child(number_label)
	var item_label := Label.new()
	FieldKit.style_tag(item_label, 11)
	item_label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	item_label.size_flags_vertical = Control.SIZE_SHRINK_END
	panel.add_child(item_label)
	slot_row.add_child(panel)
	panels.append(panel)
	labels.append(item_label)
	icons.append(icon)


func refresh() -> void:
	if not is_instance_valid(hotbar):
		return
	for index in range(slot_panels.size()):
		slot_panels[index].visible = not hotbar.get_slot_item(index).is_empty()
		item_labels[index].text = get_slot_text(hotbar.get_slot_item(index), hotbar.get_slot_count(index))
		item_icons[index].texture = FieldKit.get_item_icon(hotbar.get_slot_item(index))
		slot_panels[index].add_theme_stylebox_override(
			"panel", create_slot_style(index == hotbar.selected_slot)
		)
	for index in range(knife_panels.size()):
		knife_labels[index].text = ItemRegistry.get_display_name(ItemContainer.KNIFE_ITEM)
		knife_icons[index].texture = FieldKit.get_item_icon(ItemContainer.KNIFE_ITEM)
		knife_panels[index].add_theme_stylebox_override(
			"panel", create_slot_style(ItemContainer.is_knife_slot(hotbar.selected_slot))
		)
	for index in range(quick_panels.size()):
		var item_id := ItemContainer.QUICK_ITEMS[index]
		var count := backpack.count_item(item_id) if is_instance_valid(backpack) else 0
		quick_panels[index].visible = count > 0
		quick_labels[index].text = get_slot_text(item_id, count)
		quick_icons[index].texture = FieldKit.get_item_icon(item_id)
		quick_panels[index].add_theme_stylebox_override(
			"panel", create_slot_style(ItemContainer.QUICK_SLOT_BASE + index == hotbar.selected_slot)
		)


static func get_slot_text(item_id: String, count: int) -> String:
	var display_name := ItemRegistry.get_display_name(item_id)
	if ItemRegistry.is_stackable(item_id):
		return "%s x%d" % [display_name, count]
	return display_name


func create_slot_style(selected: bool) -> StyleBoxTexture:
	var style := StyleBoxTexture.new()
	style.texture = POUCH_SELECTED if selected else POUCH
	style.set_content_margin_all(7.0)
	return style


func _on_slots_changed(_slots: Array[String]) -> void:
	refresh()


func _on_selected_slot_changed(_index: int) -> void:
	refresh()
