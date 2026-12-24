class_name FieldKit
extends RefCounted
## The look shared by the in-game screens: each screen mimics the real object it stands for
## (backpack, wooden crate, canvas gear mat), with everything written on bits of paper.

const COLOR_INK := Color("1f2119")
const COLOR_PAPER := Color("dedbc8")
const COLOR_HIGHLIGHT := Color("e3bf57")
## Yellow marker drawn over a line on paper.
const COLOR_MARKER := Color("e3b22e")
const COLOR_RED_PEN := Color("94281a")
const COLOR_GREEN_PEN := Color("2f5d2a")
## Text straight on canvas or over the game.
const COLOR_LIGHT_TEXT := Color("eeebd8")

const PAPER_SHEET: Texture2D = preload("res://assets/ui/field_kit/paper_sheet.png")
const PAPER_STRIP: Texture2D = preload("res://assets/ui/field_kit/paper_strip.png")
const PAPER_TAG: Texture2D = preload("res://assets/ui/field_kit/paper_tag.png")


## A torn-edged piece of paper stretched behind a control.
static func create_paper_style(texture: Texture2D, margin_x: float, margin_y: float) -> StyleBoxTexture:
	var style := StyleBoxTexture.new()
	style.texture = texture
	style.content_margin_left = margin_x
	style.content_margin_right = margin_x
	style.content_margin_top = margin_y
	style.content_margin_bottom = margin_y
	return style


## Turns a label into a small paper name tag.
static func style_tag(label: Label, font_size: int) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_PAPER
	style.content_margin_left = 4.0
	style.content_margin_right = 4.0
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.4)
	style.shadow_size = 1
	label.add_theme_stylebox_override("normal", style)
	label.add_theme_color_override("font_color", COLOR_INK)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_constant_override("line_spacing", -2)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE


## Light text with a shadow, for writing on dark canvas or over the game.
static func style_light_text(label: Label, font_size: int) -> void:
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", COLOR_LIGHT_TEXT)
	label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE


## A button drawn in ink on paper: outlined, yellow marker on hover, filled while pressed.
static func style_paper_button(button: Button) -> void:
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color.TRANSPARENT
		if state == "hover":
			style.bg_color = COLOR_HIGHLIGHT
		elif state == "pressed":
			style.bg_color = COLOR_INK
		style.border_color = COLOR_INK
		style.set_border_width_all(1)
		style.content_margin_left = 12.0
		style.content_margin_right = 12.0
		style.content_margin_top = 1.0
		style.content_margin_bottom = 1.0
		button.add_theme_stylebox_override(state, style)
	button.add_theme_color_override("font_color", COLOR_INK)
	button.add_theme_color_override("font_hover_color", COLOR_INK)
	button.add_theme_color_override("font_pressed_color", COLOR_PAPER)
	button.add_theme_color_override("font_hover_pressed_color", COLOR_PAPER)
	button.add_theme_font_size_override("font_size", 14)


static func create_icon(texture: Texture2D = null) -> TextureRect:
	var icon := TextureRect.new()
	icon.texture = texture
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return icon


static func get_item_icon(item_id: String) -> Texture2D:
	var item := ItemRegistry.get_item(item_id)
	return item.icon if item != null else null
