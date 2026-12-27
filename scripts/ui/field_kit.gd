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
const COLOR_BLUE_PEN := Color("234a73")
const COLOR_GREEN_PEN := Color("2f5d2a")
## Text straight on canvas or over the game.
const COLOR_LIGHT_TEXT := Color("eeebd8")
const COLOR_HUD_EDGE := Color(0.05, 0.05, 0.04, 0.85)
const HUD_EDGE_SIZE := 6
## The team colours are made for bodies; as text over the game they need to be a little lighter.
const TEAM_TEXT_LIGHTEN := 0.25

## How solid the paper of a screen opened over the game is.
const SHEET_OPACITY := 0.94
## Ink on a form that can't be filled in right now.
const DISABLED_ALPHA := 0.4

## The project's default font is the semibold of the same family.
const FONT_TITLE: Font = preload("res://assets/fonts/ibm_plex/IBMPlexSansCondensed-Bold.ttf")
## For figures that change, like the clock and money: every digit is equally wide, so nothing jumps.
const FONT_FIGURES: Font = preload("res://assets/fonts/ibm_plex/IBMPlexMono-SemiBold.ttf")

const PAPER_SHEET: Texture2D = preload("res://assets/ui/field_kit/paper_sheet.png")
const PAPER_PAGE: Texture2D = preload("res://assets/ui/main_menu/page.webp")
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


## Turns a panel into a sheet of paper lying over the game, with everything on it printed in ink.
static func style_sheet(panel: PanelContainer, texture: Texture2D, margin: Vector2) -> void:
	var style := create_paper_style(texture, margin.x, margin.y)
	style.modulate_color = Color(1.0, 1.0, 1.0, SHEET_OPACITY)
	panel.add_theme_stylebox_override("panel", style)
	panel.theme = create_form_theme()


## Team colours dark enough to read on paper.
static func get_pen_color(team_id: int) -> Color:
	match team_id:
		Team.Id.RED:
			return COLOR_RED_PEN
		Team.Id.BLUE:
			return COLOR_BLUE_PEN
	return COLOR_INK


## Team colours light enough to read straight over the game.
static func get_hud_color(team_id: int) -> Color:
	return Team.get_color(team_id).lightened(TEAM_TEXT_LIGHTEN) if Team.is_playable(team_id) else COLOR_LIGHT_TEXT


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


## What stays on screen while playing is written straight over the game: light, with a dark edge so
## it reads against snow and night alike.
static func style_hud_text(label: Label, color: Color = COLOR_LIGHT_TEXT) -> void:
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", COLOR_HUD_EDGE)
	label.add_theme_constant_override("outline_size", HUD_EDGE_SIZE)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE


## Light text with a shadow, for writing on dark canvas or over the game.
static func style_light_text(label: Label, font_size: int) -> void:
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", COLOR_LIGHT_TEXT)
	label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE


static func create_ink_label(label_text: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = label_text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", COLOR_INK)
	return label


## The name of a screen, at the top of its sheet.
static func create_title(label_text: String, font_size: int = 32) -> Label:
	var title := create_ink_label(label_text, font_size)
	title.add_theme_font_override("font", FONT_TITLE)
	return title


## A section heading with a thick printed line under it.
static func create_heading(label_text: String) -> Label:
	var heading := create_ink_label(label_text, 15)
	style_heading(heading, COLOR_INK)
	return heading


static func style_heading(label: Label, color: Color) -> void:
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_override("font", FONT_TITLE)
	label.add_theme_stylebox_override("normal", create_line_style(color, 2, 6.0))


## Nothing but a line along the bottom, like a line to write on.
static func create_line_style(color: Color, width: int, margin: float) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color.TRANSPARENT
	style.border_color = color
	style.border_width_bottom = width
	style.content_margin_left = margin
	style.content_margin_right = margin
	return style


## Makes the fields of a form on paper (lists, number boxes, check boxes) look printed and filled
## in by hand. Set it on the sheet; everything on it, pop-up lists too, follows.
static func create_form_theme() -> Theme:
	var theme := Theme.new()
	var faded := Color(COLOR_INK, DISABLED_ALPHA)
	var line := create_line_style(COLOR_INK, 1, 6.0)
	var marked := create_line_style(COLOR_INK, 1, 6.0)
	marked.bg_color = Color(COLOR_MARKER, 0.5)
	var faded_line := create_line_style(faded, 1, 6.0)
	var none := StyleBoxEmpty.new()
	theme.set_color("font_color", "Label", COLOR_INK)

	theme.set_stylebox("normal", "LineEdit", line)
	theme.set_stylebox("focus", "LineEdit", marked)
	theme.set_stylebox("read_only", "LineEdit", faded_line)
	theme.set_color("font_color", "LineEdit", COLOR_INK)
	theme.set_color("font_uneditable_color", "LineEdit", faded)
	theme.set_color("font_selected_color", "LineEdit", COLOR_PAPER)
	theme.set_color("selection_color", "LineEdit", COLOR_INK)
	theme.set_color("caret_color", "LineEdit", COLOR_INK)

	# Arrows of our own: the box doesn't reliably apply its colours to the default white ones.
	for arrow: String in ["up", "down"]:
		for suffix: String in ["", "_hover", "_pressed", "_disabled"]:
			var color := COLOR_INK
			if suffix == "_disabled":
				color = faded
			elif not suffix.is_empty():
				color = COLOR_RED_PEN
			theme.set_icon(arrow + suffix, "SpinBox", create_arrow_icon(arrow == "up", color))
			theme.set_color(arrow + suffix + "_icon_modulate", "SpinBox", Color.WHITE)
		for suffix: String in ["", "_hovered", "_pressed", "_disabled"]:
			theme.set_stylebox(arrow + "_background" + suffix, "SpinBox", none)

	theme.set_stylebox("normal", "OptionButton", line)
	theme.set_stylebox("hover", "OptionButton", marked)
	theme.set_stylebox("pressed", "OptionButton", marked)
	theme.set_stylebox("disabled", "OptionButton", faded_line)
	theme.set_stylebox("focus", "OptionButton", none)
	theme.set_constant("modulate_arrow", "OptionButton", 1)
	for state: String in ["normal", "hover", "pressed", "disabled", "hover_pressed", "focus"]:
		theme.set_stylebox(state, "CheckBox", none)
	for type: String in ["OptionButton", "CheckBox"]:
		for color_name: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			theme.set_color(color_name, type, COLOR_INK)
		theme.set_color("font_disabled_color", type, faded)

	var list := StyleBoxFlat.new()
	list.bg_color = COLOR_PAPER
	list.border_color = COLOR_INK
	list.set_border_width_all(1)
	list.set_content_margin_all(4.0)
	theme.set_stylebox("panel", "PopupMenu", list)
	var marker := StyleBoxFlat.new()
	marker.bg_color = COLOR_HIGHLIGHT
	theme.set_stylebox("hover", "PopupMenu", marker)
	theme.set_color("font_color", "PopupMenu", COLOR_INK)
	theme.set_color("font_hover_color", "PopupMenu", COLOR_INK)
	# The list's field already shows which one is picked.
	var no_icon := ImageTexture.create_from_image(Image.create_empty(2, 2, false, Image.FORMAT_RGBA8))
	theme.set_icon("radio_checked", "PopupMenu", no_icon)
	theme.set_icon("radio_unchecked", "PopupMenu", no_icon)

	var track := StyleBoxLine.new()
	track.color = COLOR_INK
	track.thickness = 2
	theme.set_stylebox("slider", "HSlider", track)
	theme.set_stylebox("grabber_area", "HSlider", none)
	theme.set_stylebox("grabber_area_highlight", "HSlider", none)
	theme.set_icon("grabber", "HSlider", create_slider_mark(COLOR_BLUE_PEN))
	theme.set_icon("grabber_highlight", "HSlider", create_slider_mark(COLOR_RED_PEN))
	theme.set_icon("grabber_disabled", "HSlider", create_slider_mark(faded))

	var grabber := StyleBoxFlat.new()
	grabber.bg_color = Color(COLOR_INK, 0.5)
	for state: String in ["grabber", "grabber_highlight", "grabber_pressed"]:
		theme.set_stylebox(state, "VScrollBar", grabber)
	return theme


static func create_arrow_icon(points_up: bool, color: Color) -> Texture2D:
	return create_pen_icon(Vector2i(16, 8), "M4 6 L8 2 L12 6" if points_up else "M4 2 L8 6 L12 2", color, 2.0)


## A thick stroke across the slider's line.
static func create_slider_mark(color: Color) -> Texture2D:
	return create_pen_icon(Vector2i(14, 22), "M8 2 L6 20", color, 4.0)


## An SVG path as an icon that stays sharp at any screen size.
static func create_pen_icon(size: Vector2i, path: String, color: Color, width: float) -> Texture2D:
	return DPITexture.create_from_string(
		'<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d"><path d="%s" fill="none" stroke="#%s" stroke-opacity="%.2f" stroke-width="%.1f" stroke-linecap="round"/></svg>'
		% [size.x, size.y, path, color.to_html(false), color.a, width]
	)


## A button drawn in ink on paper: outlined, yellow marker on hover, filled while pressed. The main
## button of a sheet is filled from the start.
static func style_paper_button(button: Button, is_main: bool = false) -> void:
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color.TRANSPARENT
		if state == "normal" and is_main:
			style.bg_color = COLOR_INK
		elif state == "hover":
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
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = COLOR_BLUE_PEN
	focus.set_border_width_all(2)
	button.add_theme_stylebox_override("focus", focus)
	button.add_theme_color_override("font_color", COLOR_PAPER if is_main else COLOR_INK)
	button.add_theme_color_override("font_focus_color", COLOR_PAPER if is_main else COLOR_INK)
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
