class_name BuyMenuRow
extends Button
## One line of the buy screen's order form: name, picture, note (a gun's ammo), how many the player
## has, and the price. A yellow marker shows the line under the mouse; a price the player can't
## afford is crossed out in red pen.

const ROW_HEIGHT := 34.0
const NAME_WIDTH := 100.0
const PICTURE_SIZE := Vector2(92.0, 28.0)
const COUNT_WIDTH := 48.0
const PRICE_WIDTH := 62.0
const COLOR_LINE := Color("6f6f5d")
const FADED_ALPHA := 0.55
const INK_SHADER: Shader = preload("res://scripts/ui/ink_picture.gdshader")

## Everything written on the line; faded while it can't be bought.
var content: HBoxContainer
var count_label: Label
var price_label: Label
var is_crossed_out: bool = false


func _init(item: ItemDefinition = null, note: String = "") -> void:
	custom_minimum_size.y = ROW_HEIGHT
	focus_mode = Control.FOCUS_NONE
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		add_theme_stylebox_override(state, create_line_style(state))
	content = HBoxContainer.new()
	content.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 6.0
	content.offset_right = -6.0
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(content)
	if item == null:
		return
	add_label(BuyMenu.get_name_text(item), NAME_WIDTH)
	var picture := FieldKit.create_icon(item.icon)
	picture.custom_minimum_size = PICTURE_SIZE
	picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var ink := ShaderMaterial.new()
	ink.shader = INK_SHADER
	picture.material = ink
	content.add_child(picture)
	var note_label := add_label(note, 0.0, 13)
	note_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note_label.clip_text = true
	count_label = add_label("", COUNT_WIDTH, 13)
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	price_label = add_label("", PRICE_WIDTH)
	price_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	for figure: Label in [count_label, price_label]:
		figure.add_theme_font_override("font", FieldKit.FONT_FIGURES)
	price_label.draw.connect(_on_price_draw)


func add_label(label_text: String, width: float, font_size: int = 15) -> Label:
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.x = width
	label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	content.add_child(label)
	return label


static func create_line_style(state: String) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color.TRANSPARENT
	if state == "hover":
		style.bg_color = Color(FieldKit.COLOR_MARKER, 0.6)
	elif state == "pressed":
		style.bg_color = FieldKit.COLOR_MARKER
	style.border_color = COLOR_LINE
	style.border_width_bottom = 1
	return style


func update_state(price: int, count_text: String, can_buy: bool, too_expensive: bool) -> void:
	price_label.text = "$%d" % price
	count_label.text = count_text
	disabled = not can_buy
	content.modulate.a = 1.0 if can_buy else FADED_ALPHA
	if is_crossed_out != too_expensive:
		is_crossed_out = too_expensive
		price_label.queue_redraw()


func _on_price_draw() -> void:
	if not is_crossed_out:
		return
	var font := price_label.get_theme_font("font")
	var width := font.get_string_size(price_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, price_label.get_theme_font_size("font_size")).x
	var right := price_label.size.x
	var middle := price_label.size.y * 0.5
	# Undoes the line's fading, so the pen stays bright red.
	var pen := Color(FieldKit.COLOR_RED_PEN, 1.0 / FADED_ALPHA)
	price_label.draw_polyline(PackedVector2Array([
		Vector2(right - width - 4.0, middle + 3.0),
		Vector2(right - width * 0.5, middle - 1.0),
		Vector2(right + 3.0, middle + 1.0),
	]), pen, 2.0, true)
