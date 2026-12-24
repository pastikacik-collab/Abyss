class_name BuyMenu
extends CanvasLayer
## The Team Deathmatch buy screen: an order form on a sheet of paper. Opens by itself when the freeze
## time starts and with B while buy time lasts. Lists everything with a price, in two columns, with
## the player's money and the buy time left. Every click is one purchase request; the server
## checks money, buy time, carry limits and room, and its answer shows at the bottom.

signal buy_requested(item_id: String)

const SHEET_SIZE := Vector2(980.0, 540.0)
## The game shows through the paper a little.
const PAPER_OPACITY := 0.92
## Kept free at the bottom of the screen, so the sheet never covers the hotbar.
const HOTBAR_HEIGHT := 96.0
const RESULT_SECONDS := 2.5
## "side" is the column of the form it's in: 0 left, 1 right.
const COLUMNS: Array[Dictionary] = [
	{"title": "Weapons", "kind": ItemDefinition.Kind.FIREARM, "side": 0},
	{"title": "Ammo", "kind": ItemDefinition.Kind.AMMO, "side": 1},
	{"title": "Grenades", "kind": ItemDefinition.Kind.THROWABLE, "side": 1},
	{"title": "Medical", "kind": ItemDefinition.Kind.MEDICAL, "side": 1},
	{"title": "Armor", "kind": ItemDefinition.Kind.ARMOR, "side": 0},
]
## The money figure on the match HUD.
const COLOR_MONEY := Color(0.45, 0.9, 0.45)

var match_director: MatchDirector
## The local player's carried items, for "have 1/2" and the limit check. Null when not alive.
var equipment: EquipmentController
var money_label: Label
var time_label: Label
var result_label: Label
## item id -> its line on the form.
var buttons: Dictionary[String, BuyMenuRow] = {}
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
	center.offset_bottom = -HOTBAR_HEIGHT
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = SHEET_SIZE
	var paper := FieldKit.create_paper_style(FieldKit.PAPER_SHEET, 36.0, 22.0)
	paper.modulate_color = Color(1.0, 1.0, 1.0, PAPER_OPACITY)
	panel.add_theme_stylebox_override("panel", paper)
	center.add_child(panel)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	panel.add_child(content)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	content.add_child(header)
	var title := create_ink_label("Buy equipment", 28)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	time_label = add_form_box(header, "Time left")
	money_label = add_form_box(header, "Money")

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 32)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(columns)
	var sides: Array[VBoxContainer] = []
	for _side in range(2):
		var side := VBoxContainer.new()
		side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		side.add_theme_constant_override("separation", 10)
		columns.add_child(side)
		sides.append(side)
	for column in COLUMNS:
		sides[int(column.side)].add_child(build_section(str(column.title), int(column.kind)))

	var footer := HBoxContainer.new()
	content.add_child(footer)
	result_label = create_ink_label("", 16)
	result_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(result_label)
	footer.add_child(create_ink_label("B or Esc to close", 14))


static func create_ink_label(label_text: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = label_text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	return label


## A printed box with a caption and a figure to read off. Returns the figure's label.
func add_form_box(parent: Control, caption: String) -> Label:
	var box := PanelContainer.new()
	box.custom_minimum_size.x = 170.0
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var style := StyleBoxFlat.new()
	style.bg_color = Color.TRANSPARENT
	style.border_color = FieldKit.COLOR_INK
	style.set_border_width_all(2)
	style.content_margin_left = 10.0
	style.content_margin_right = 10.0
	style.content_margin_top = 1.0
	style.content_margin_bottom = 1.0
	box.add_theme_stylebox_override("panel", style)
	parent.add_child(box)
	var row := HBoxContainer.new()
	box.add_child(row)
	var caption_label := create_ink_label(caption, 14)
	caption_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(caption_label)
	var figure := create_ink_label("", 20)
	row.add_child(figure)
	return figure


func build_section(title: String, kind: int) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 0)
	var heading := create_ink_label(title, 15)
	var underline := StyleBoxFlat.new()
	underline.bg_color = Color.TRANSPARENT
	underline.border_color = FieldKit.COLOR_INK
	underline.border_width_bottom = 2
	underline.content_margin_left = 6.0
	heading.add_theme_stylebox_override("normal", underline)
	section.add_child(heading)
	for item in get_items_for_sale(kind):
		var row := BuyMenuRow.new(item, get_ammo_text(item))
		row.name = "Buy_%s" % item.id
		row.pressed.connect(func() -> void: buy_requested.emit(item.id))
		section.add_child(row)
		buttons[item.id] = row
	return section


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
		result_label.add_theme_color_override("font_color", FieldKit.COLOR_GREEN_PEN)
	else:
		result_label.text = reason
		result_label.add_theme_color_override("font_color", FieldKit.COLOR_RED_PEN)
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
	time_label.text = MatchHud.format_clock(seconds) if seconds >= 0.0 else "Over"
	for item_id in buttons:
		var item := ItemRegistry.get_item(item_id)
		var carried := equipment.count_towards_limit(item_id) if is_instance_valid(equipment) else 0
		var price := match_director.get_price_from_state(item_id)
		var at_limit := item.buy_limit > 0 and carried + item.buy_amount > item.buy_limit
		var can_buy := price <= money and not at_limit and seconds >= 0.0
		buttons[item_id].update_state(price, get_count_text(item, carried), can_buy, price > money)


## "5.45 ×30": the name, with how many one purchase gives.
static func get_name_text(item: ItemDefinition) -> String:
	var text := item.display_name if not item.display_name.is_empty() else item.id
	return "%s ×%d" % [text, item.buy_amount] if item.buy_amount > 1 else text


## How many the player has, out of the most they can buy up to.
static func get_count_text(item: ItemDefinition, carried: int) -> String:
	if item.buy_limit > 0:
		return "%d/%d" % [carried, item.buy_limit]
	return str(carried) if carried > 0 else ""


## The ammo a gun on the buy screen takes ("5.45"), or "" for items that aren't guns.
static func get_ammo_text(item: ItemDefinition) -> String:
	if item == null or item.kind != ItemDefinition.Kind.FIREARM:
		return ""
	var weapon := item.data as WeaponDefinition
	if weapon != null and not weapon.ammo_item_id.is_empty():
		return ItemRegistry.get_display_name(weapon.ammo_item_id)
	if item.data is GrenadeDefinition:
		return "1 rocket, loaded"
	return ""
