class_name BuyMenu
extends CanvasLayer
## The Team Deathmatch buy screen. Opens by itself when the freeze time starts and with B while
## buy time lasts. Lists everything with a price, in four columns (weapons, ammo, grenades, medical and armor), with
## the player's money and the buy time left. Every click is one purchase request; the server
## checks money, buy time, carry limits and room, and its answer shows at the bottom.

signal buy_requested(item_id: String)

const PANEL_SIZE := Vector2(980.0, 300.0)
const BUTTON_HEIGHT := 46.0
const BUTTON_HEIGHT_TWO_LINES := 58.0
const RESULT_SECONDS := 2.5
const COLUMNS: Array[Dictionary] = [
	{"title": "WEAPONS", "kind": ItemDefinition.Kind.FIREARM},
	{"title": "AMMO", "kind": ItemDefinition.Kind.AMMO},
	{"title": "GRENADES", "kind": ItemDefinition.Kind.THROWABLE},
	{"title": "MEDICAL", "kind": ItemDefinition.Kind.MEDICAL},
	{"title": "ARMOR", "kind": ItemDefinition.Kind.ARMOR, "below_previous": true},
]
const COLOR_MONEY := Color(0.45, 0.9, 0.45)
const COLOR_REFUSED := Color(1.0, 0.45, 0.4)
const COLOR_HINT := Color(0.7, 0.7, 0.7)

var match_director: MatchDirector
## The local player's carried items, for "have 1/2" and the limit check. Null when not alive.
var equipment: EquipmentController
var money_label: Label
var time_label: Label
var result_label: Label
## item id -> its button.
var buttons: Dictionary[String, Button] = {}
var result_seconds: float = 0.0


func _ready() -> void:
	layer = 6
	visible = false
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = PANEL_SIZE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.1, 0.94)
	style.border_color = Color(0.75, 0.75, 0.75)
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(18.0)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 14)
	panel.add_child(content)

	var header := HBoxContainer.new()
	content.add_child(header)
	var title := Label.new()
	title.text = "BUY EQUIPMENT"
	title.add_theme_font_size_override("font_size", 24)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	time_label = Label.new()
	time_label.add_theme_font_size_override("font_size", 16)
	time_label.add_theme_color_override("font_color", COLOR_HINT)
	time_label.custom_minimum_size.x = 150.0
	header.add_child(time_label)
	money_label = Label.new()
	money_label.add_theme_font_size_override("font_size", 24)
	money_label.add_theme_color_override("font_color", COLOR_MONEY)
	money_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	money_label.custom_minimum_size.x = 120.0
	header.add_child(money_label)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(columns)
	var previous: VBoxContainer = null
	for column in COLUMNS:
		var section := build_column(str(column.title), int(column.kind))
		if column.get("below_previous", false):
			previous.add_child(section)
		else:
			columns.add_child(section)
			previous = section

	var footer := HBoxContainer.new()
	content.add_child(footer)
	result_label = Label.new()
	result_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(result_label)
	var hint := Label.new()
	hint.text = "B / Esc  close"
	hint.add_theme_color_override("font_color", COLOR_HINT)
	footer.add_child(hint)


func build_column(title: String, kind: int) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 8)
	var label := Label.new()
	label.text = title
	label.add_theme_color_override("font_color", COLOR_HINT)
	column.add_child(label)
	for item in get_items_for_sale(kind):
		var button := Button.new()
		button.name = "Buy_%s" % item.id
		# Guns show their ammo on a second line.
		button.custom_minimum_size.y = BUTTON_HEIGHT_TWO_LINES if not get_ammo_text(item).is_empty() else BUTTON_HEIGHT
		button.focus_mode = Control.FOCUS_NONE
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.pressed.connect(func() -> void: buy_requested.emit(item.id))
		column.add_child(button)
		buttons[item.id] = button
	return column


## Items of one kind with a price, cheapest first.
static func get_items_for_sale(kind: int) -> Array[ItemDefinition]:
	var result: Array[ItemDefinition] = []
	for item in ItemRegistry.get_all():
		if item.price > 0 and int(item.kind) == kind:
			result.append(item)
	result.sort_custom(func(a: ItemDefinition, b: ItemDefinition) -> bool:
		return a.price < b.price if a.price != b.price else a.id < b.id
	)
	return result


func open(director: MatchDirector, local_equipment: EquipmentController) -> void:
	match_director = director
	equipment = local_equipment
	result_label.text = ""
	result_seconds = 0.0
	visible = true
	refresh()


func close() -> void:
	visible = false
	equipment = null


func is_open() -> bool:
	return visible


func show_result(item_id: String, reason: String) -> void:
	if reason.is_empty():
		result_label.text = "Bought %s" % ItemRegistry.get_display_name(item_id)
		result_label.add_theme_color_override("font_color", COLOR_MONEY)
	else:
		result_label.text = reason
		result_label.add_theme_color_override("font_color", COLOR_REFUSED)
	result_seconds = RESULT_SECONDS
	refresh()


func _process(delta: float) -> void:
	if not visible:
		return
	if result_seconds > 0.0:
		result_seconds -= delta
		if result_seconds <= 0.0:
			result_label.text = ""
	refresh()


func refresh() -> void:
	if match_director == null:
		return
	var money := maxi(match_director.get_money_from_state(multiplayer.get_unique_id()), 0)
	money_label.text = "$%d" % money
	var seconds := match_director.get_buy_seconds_left()
	time_label.text = "Buy time %s" % MatchHud.format_clock(seconds) if seconds >= 0.0 else "Buy time over"
	for item_id in buttons:
		var item := ItemRegistry.get_item(item_id)
		var carried := equipment.count_towards_limit(item_id) if is_instance_valid(equipment) else 0
		var price := match_director.get_price_from_state(item_id)
		buttons[item_id].text = get_button_text(item, price, carried)
		var at_limit := item.buy_limit > 0 and carried + item.buy_amount > item.buy_limit
		buttons[item_id].disabled = price > money or at_limit or seconds < 0.0


static func get_button_text(item: ItemDefinition, price: int, carried: int) -> String:
	var label := item.display_name if not item.display_name.is_empty() else item.id
	if item.buy_amount > 1:
		label += " ×%d" % item.buy_amount
	var have := ""
	if item.buy_limit > 0:
		have = "   (%d/%d)" % [carried, item.buy_limit]
	elif carried > 0:
		have = "   (%d)" % carried
	var text := "%s   $%d%s" % [label, price, have]
	var ammo := get_ammo_text(item)
	return text if ammo.is_empty() else "%s\n%s" % [text, ammo]


## The ammo a gun on the buy screen takes ("Ammo: 5.45"), or "" for items that aren't guns.
static func get_ammo_text(item: ItemDefinition) -> String:
	if item == null or item.kind != ItemDefinition.Kind.FIREARM:
		return ""
	var weapon := item.data as WeaponDefinition
	if weapon != null and not weapon.ammo_item_id.is_empty():
		return "Ammo: %s" % ItemRegistry.get_display_name(weapon.ammo_item_id)
	if item.data is GrenadeDefinition:
		return "Ammo: 1 rocket, loaded"
	return ""
