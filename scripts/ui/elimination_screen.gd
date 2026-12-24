extends CanvasLayer
## Shown when the local player is out: a paper note with a red stamp across it. GameRoot fills in the
## message and the hint.

const STAMP_TILT_DEGREES := -4.0

@onready var panel: PanelContainer = $Center/Panel
@onready var stamp: Label = $Center/Panel/Content/StampSpace/Title


func _ready() -> void:
	FieldKit.style_sheet(panel, FieldKit.PAPER_SHEET, Vector2(36.0, 26.0))
	var frame := StyleBoxFlat.new()
	frame.draw_center = false
	frame.border_color = FieldKit.COLOR_RED_PEN
	frame.set_border_width_all(4)
	# Only rounded boxes get smooth edges, which a tilted one needs.
	frame.set_corner_radius_all(3)
	frame.content_margin_left = 16.0
	frame.content_margin_right = 16.0
	stamp.add_theme_stylebox_override("normal", frame)
	stamp.add_theme_color_override("font_color", FieldKit.COLOR_RED_PEN)
	stamp.add_theme_font_override("font", FieldKit.FONT_TITLE)
	stamp.pivot_offset = stamp.size * 0.5
	stamp.rotation_degrees = STAMP_TILT_DEGREES
