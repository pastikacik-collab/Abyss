class_name ItemPricesScreen
extends CanvasLayer
## Admin only: the price of everything on the Team Deathmatch buy screen, and the money players
## get (TeamDeathmatchMode.MONEY_SETTINGS). A change goes to the server at once and applies from
## the next purchase or payment, for everyone, for the rest of the session.
## Opened from the admin page of the pause menu.

signal price_change_requested(item_id: String, price: int)
signal money_change_requested(key: String, amount: int)
signal reset_requested
signal close_requested

const PRICE_STEP := 50
const COLOR_HINT := Color(0.7, 0.7, 0.7)

## item id -> its price box.
var spin_boxes: Dictionary[String, SpinBox] = {}
## item id -> "default $300" next to the box.
var default_labels: Dictionary[String, Label] = {}
## Money rule key -> its box, and its "default $300" label.
var money_spin_boxes: Dictionary[String, SpinBox] = {}
var money_default_labels: Dictionary[String, Label] = {}


func _ready() -> void:
	layer = 7
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.5)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(900.0, 0.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.1, 0.96)
	style.border_color = Color(0.75, 0.75, 0.75)
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(18.0)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	panel.add_child(content)
	var title := Label.new()
	title.text = "PRICES AND MONEY"
	title.add_theme_font_size_override("font_size", 24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(title)
	var note := Label.new()
	note.text = "Changes apply at once, for everyone."
	note.add_theme_color_override("font_color", COLOR_HINT)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(note)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 30)
	content.add_child(columns)

	var items_grid := add_column(columns, "ITEMS")
	for item in get_items_for_sale():
		var item_name := item.display_name if not item.display_name.is_empty() else item.id
		if item.buy_amount > 1:
			item_name += " ×%d" % item.buy_amount
		var spin := add_row(items_grid, "Price_%s" % item.id, item_name, "", item.price)
		spin.value_changed.connect(func(value: float) -> void: price_change_requested.emit(item.id, int(value)))
		spin_boxes[item.id] = spin
		default_labels[item.id] = items_grid.get_child(items_grid.get_child_count() - 1) as Label

	var money_grid := add_column(columns, "MONEY")
	for setting in TeamDeathmatchMode.MONEY_SETTINGS:
		var key := String(setting.key)
		var spin := add_row(money_grid, "Money_%s" % key, str(setting.label), str(setting.hint), int(setting.default))
		spin.value_changed.connect(func(value: float) -> void: money_change_requested.emit(key, int(value)))
		money_spin_boxes[key] = spin
		money_default_labels[key] = money_grid.get_child(money_grid.get_child_count() - 1) as Label

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	content.add_child(buttons)
	var reset := Button.new()
	reset.text = "Reset all to default"
	reset.custom_minimum_size = Vector2(0.0, 40.0)
	reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset.pressed.connect(func() -> void: reset_requested.emit())
	buttons.add_child(reset)
	var close := Button.new()
	close.text = "Close"
	close.custom_minimum_size = Vector2(0.0, 40.0)
	close.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close.pressed.connect(func() -> void: close_requested.emit())
	buttons.add_child(close)


## A titled column of name / box / default rows.
func add_column(parent: Control, heading: String) -> GridContainer:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 8)
	parent.add_child(column)
	var label := Label.new()
	label.text = heading
	label.add_theme_color_override("font_color", COLOR_HINT)
	column.add_child(label)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 6)
	column.add_child(grid)
	return grid


## Adds a row and returns its box; the row's last child is its "default" label.
func add_row(grid: GridContainer, box_name: String, text: String, tooltip: String, default_amount: int) -> SpinBox:
	var name_label := Label.new()
	name_label.text = text
	name_label.tooltip_text = tooltip
	name_label.mouse_filter = Control.MOUSE_FILTER_PASS
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(name_label)
	var spin := SpinBox.new()
	spin.name = box_name
	spin.min_value = 0
	spin.max_value = MatchDirector.MAX_PRICE
	spin.step = PRICE_STEP
	spin.prefix = "$"
	spin.custom_minimum_size.x = 130.0
	spin.tooltip_text = tooltip
	spin.value = default_amount
	grid.add_child(spin)
	var default_label := Label.new()
	default_label.text = "default $%d" % default_amount
	default_label.add_theme_color_override("font_color", COLOR_HINT)
	grid.add_child(default_label)
	return spin


## Everything with a price of its own, in the buy screen's order.
static func get_items_for_sale() -> Array[ItemDefinition]:
	var result: Array[ItemDefinition] = []
	for column in BuyMenu.COLUMNS:
		result.append_array(BuyMenu.get_items_for_sale(int(column.kind)))
	return result


## Shows the server's prices (from the match state) without sending them back. A box being typed
## in keeps what the admin is typing.
func show_prices(prices: Dictionary) -> void:
	for item_id in spin_boxes:
		if not prices.has(item_id):
			continue
		var spin := spin_boxes[item_id]
		if spin.get_line_edit().has_focus():
			continue
		spin.set_value_no_signal(int(prices[item_id]))
		var item := ItemRegistry.get_item(item_id)
		var changed := item != null and int(prices[item_id]) != item.price
		default_labels[item_id].modulate = Color(1.0, 0.8, 0.4) if changed else Color.WHITE


## Shows the server's money rules (from the match state) without sending them back.
func show_money_settings(amounts: Dictionary) -> void:
	for key in money_spin_boxes:
		if not amounts.has(key):
			continue
		var spin := money_spin_boxes[key]
		if spin.get_line_edit().has_focus():
			continue
		var amount := int(amounts[key])
		spin.set_value_no_signal(amount)
		var changed := amount != MatchDirector.get_money_setting_default(StringName(key))
		money_default_labels[key].modulate = Color(1.0, 0.8, 0.4) if changed else Color.WHITE
