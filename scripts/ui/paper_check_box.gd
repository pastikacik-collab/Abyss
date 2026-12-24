class_name PaperCheckBox
extends CheckBox
## A printed box on a paper form, ticked with a blue pen.

const BOX_SIZE := 17.0
const ICON_SPACE := Vector2i(26, 24)

## Keeps room beside the text for the box, which is drawn here so it's sharp at any screen size.
static var empty_icon: ImageTexture


func _init() -> void:
	if empty_icon == null:
		empty_icon = ImageTexture.create_from_image(Image.create_empty(ICON_SPACE.x, ICON_SPACE.y, false, Image.FORMAT_RGBA8))
	for icon_name: String in ["checked", "unchecked", "checked_disabled", "unchecked_disabled"]:
		add_theme_icon_override(icon_name, empty_icon)


func _draw() -> void:
	var fade := FieldKit.DISABLED_ALPHA if disabled else 1.0
	var corner := Vector2(2.0, roundf((size.y - BOX_SIZE) * 0.5))
	draw_rect(Rect2(corner, Vector2(BOX_SIZE, BOX_SIZE)), Color(FieldKit.COLOR_INK, fade), false, 1.5, true)
	if button_pressed:
		draw_polyline(PackedVector2Array([
			corner + Vector2(3.0, 7.0), corner + Vector2(6.0, 9.5), corner + Vector2(8.0, 14.0),
			corner + Vector2(13.0, 4.0), corner + Vector2(21.0, -3.0),
		]), Color(FieldKit.COLOR_BLUE_PEN, fade), 2.6, true)
