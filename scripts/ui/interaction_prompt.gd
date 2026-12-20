class_name InteractionPrompt
extends CanvasLayer
## A small white dot in the middle of the screen while the player looks at something F acts on,
## with the key and what it would do next to it ("F  Pick up AK-74M"). Hidden otherwise.

const DOT_RADIUS := 2.5
const DOT_OUTLINE := 1.0
const LABEL_GAP := 12.0
const FONT_SIZE := 15

var root: Control
var dot: Control
var key_badge: PanelContainer
var action_label: Label
var current_action: String = ""
## A short message shown instead of the action (e.g. "In use"), and how long it has left.
var flash_text: String = ""
var flash_seconds: float = 0.0


func _ready() -> void:
	layer = 5
	root = Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	dot = Control.new()
	dot.name = "Dot"
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.set_anchors_preset(Control.PRESET_CENTER)
	dot.draw.connect(_draw_dot)
	root.add_child(dot)

	var row := HBoxContainer.new()
	row.name = "Action"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_anchors_preset(Control.PRESET_CENTER)
	row.position = Vector2(LABEL_GAP, -FONT_SIZE * 0.75)
	row.add_theme_constant_override("separation", 6)
	dot.add_child(row)

	key_badge = PanelContainer.new()
	key_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = Color(0.0, 0.0, 0.0, 0.45)
	badge_style.border_color = Color(1.0, 1.0, 1.0, 0.85)
	badge_style.set_border_width_all(1)
	badge_style.set_corner_radius_all(2)
	badge_style.content_margin_left = 5.0
	badge_style.content_margin_right = 5.0
	key_badge.add_theme_stylebox_override("panel", badge_style)
	var key_label := Label.new()
	key_label.text = "F"
	key_label.add_theme_font_size_override("font_size", FONT_SIZE - 2)
	key_label.add_theme_color_override("font_color", Color.WHITE)
	key_badge.add_child(key_label)
	row.add_child(key_badge)

	action_label = Label.new()
	action_label.name = "Text"
	action_label.add_theme_font_size_override("font_size", FONT_SIZE)
	action_label.add_theme_color_override("font_color", Color.WHITE)
	action_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	action_label.add_theme_constant_override("shadow_offset_x", 1)
	action_label.add_theme_constant_override("shadow_offset_y", 1)
	row.add_child(action_label)

	set_action("")


## Shows `text` next to the dot for a moment, without the key badge.
func flash(text: String, seconds: float = 1.5) -> void:
	flash_text = text
	flash_seconds = seconds


func _process(delta: float) -> void:
	if flash_seconds > 0.0:
		flash_seconds -= delta
		if flash_seconds <= 0.0:
			flash_text = ""


## Shows the dot and `action`, or hides both when it's empty.
func set_action(action: String) -> void:
	if not flash_text.is_empty():
		key_badge.visible = false
		action_label.text = flash_text
		root.visible = true
		return
	key_badge.visible = true
	current_action = action
	action_label.text = action
	root.visible = not action.is_empty()


func _draw_dot() -> void:
	dot.draw_circle(Vector2.ZERO, DOT_RADIUS + DOT_OUTLINE, Color(0.0, 0.0, 0.0, 0.6))
	dot.draw_circle(Vector2.ZERO, DOT_RADIUS, Color.WHITE)
