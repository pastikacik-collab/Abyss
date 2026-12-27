class_name StaminaBar
extends Control
## The local player's stamina, just above the body health figure (bottom right): "STAMINA" and how
## much is left, over a bar cut in quarters. It fades in once stamina is used and out again once it
## is full. Low it turns amber; out of breath (run dry: no sprinting until it is full again) it is
## red, pulses and says so.

const WIDTH := 118.0
const BAR_HEIGHT := 9.0
const HEADER_HEIGHT := 16.0
const GAP := 3.0
## Bottom right of the screen, right above the body health figure.
const OFFSET_RIGHT := -16.0
const OFFSET_BOTTOM := -264.0
const LOW_FRACTION := 0.25
const COLOR_FILL := FieldKit.COLOR_LIGHT_TEXT
const COLOR_LOW := FieldKit.COLOR_MARKER
const COLOR_EXHAUSTED := Color("d4482f")
const COLOR_BACK := Color(0.05, 0.05, 0.04, 0.55)
const COLOR_EDGE := FieldKit.COLOR_HUD_EDGE
const COLOR_TICK := Color(0.05, 0.05, 0.04, 0.5)
## How fast the bar follows the stamina, and fades, per second.
const FOLLOW_SPEED := 2.5
const FADE_SPEED := 4.0
## Seconds a full bar stays before it fades out.
const FULL_LINGER := 0.6
const PULSE_SPEED := 7.0
const TEXT_STAMINA := "STAMINA"
const TEXT_EXHAUSTED := "OUT OF BREATH"

var stamina: StaminaComponent
var title: Label
var figure: Label
var bar: Control
## What the bar shows, following the stamina smoothly.
var shown_fraction: float = 1.0
var full_time: float = 0.0
var pulse_time: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	offset_left = OFFSET_RIGHT - WIDTH
	offset_right = OFFSET_RIGHT
	offset_top = OFFSET_BOTTOM - HEADER_HEIGHT - GAP - BAR_HEIGHT
	offset_bottom = OFFSET_BOTTOM
	title = make_label(FieldKit.FONT_TITLE, HORIZONTAL_ALIGNMENT_LEFT)
	title.name = "Title"
	figure = make_label(FieldKit.FONT_FIGURES, HORIZONTAL_ALIGNMENT_RIGHT)
	figure.name = "Figure"
	bar = Control.new()
	bar.name = "Bar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.position = Vector2(0.0, HEADER_HEIGHT + GAP)
	bar.size = Vector2(WIDTH, BAR_HEIGHT)
	bar.draw.connect(draw_bar)
	add_child(bar)
	modulate.a = 0.0
	visible = false


func make_label(font: Font, alignment: HorizontalAlignment) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", 12)
	FieldKit.style_hud_text(label)
	label.add_theme_constant_override("outline_size", 4)
	label.horizontal_alignment = alignment
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	label.position = Vector2.ZERO
	label.size = Vector2(WIDTH, HEADER_HEIGHT)
	add_child(label)
	return label


## The local player's stamina, or null while there is none (dead, spectating).
func track(new_stamina: StaminaComponent) -> void:
	if new_stamina != stamina and is_instance_valid(new_stamina):
		shown_fraction = new_stamina.get_fraction()
	stamina = new_stamina


func _process(delta: float) -> void:
	refresh(delta)


## Wanted on screen: stamina in use, or just back to full (it lingers a moment, then fades).
func is_showing() -> bool:
	return is_instance_valid(stamina) and (stamina.get_fraction() < 1.0 or full_time < FULL_LINGER)


func refresh(delta: float = 0.0) -> void:
	if not is_instance_valid(stamina):
		modulate.a = 0.0
		visible = false
		return
	var fraction := stamina.get_fraction()
	full_time = full_time + delta if fraction >= 1.0 else 0.0
	# Draining follows at once; filling up glides.
	shown_fraction = fraction if fraction < shown_fraction else move_toward(shown_fraction, fraction, FOLLOW_SPEED * delta)
	if delta <= 0.0:
		shown_fraction = fraction
	pulse_time = pulse_time + delta if stamina.is_exhausted else 0.0
	var target_alpha := 1.0 if is_showing() else 0.0
	modulate.a = target_alpha if delta <= 0.0 else move_toward(modulate.a, target_alpha, FADE_SPEED * delta)
	visible = modulate.a > 0.0
	var color := get_fill_color()
	title.text = TEXT_EXHAUSTED if stamina.is_exhausted else TEXT_STAMINA
	title.add_theme_color_override("font_color", COLOR_EXHAUSTED if stamina.is_exhausted else COLOR_FILL)
	# Out of breath the words take the room; the bar shows how far it has filled.
	figure.visible = not stamina.is_exhausted
	figure.text = "%d%%" % floori(fraction * 100.0)
	figure.add_theme_color_override("font_color", color)
	bar.queue_redraw()


func get_fill_color() -> Color:
	if not is_instance_valid(stamina):
		return COLOR_FILL
	if stamina.is_exhausted:
		# Pulses between full red and a darker red.
		return COLOR_EXHAUSTED.darkened(0.35 * (0.5 + 0.5 * sin(pulse_time * PULSE_SPEED)))
	return COLOR_LOW if stamina.get_fraction() <= LOW_FRACTION else COLOR_FILL


func draw_bar() -> void:
	var whole := Rect2(Vector2.ZERO, bar.size)
	var back := StyleBoxFlat.new()
	back.bg_color = COLOR_BACK
	back.border_color = COLOR_EDGE
	back.set_border_width_all(1)
	back.set_corner_radius_all(4)
	bar.draw_style_box(back, whole)
	var inner := whole.grow(-2.0)
	var filled := Rect2(inner.position, Vector2(inner.size.x * clampf(shown_fraction, 0.0, 1.0), inner.size.y))
	if filled.size.x >= 1.0:
		var fill := StyleBoxFlat.new()
		fill.bg_color = get_fill_color()
		fill.set_corner_radius_all(2)
		bar.draw_style_box(fill, filled)
		# A light shine along the top half.
		var shine := Rect2(filled.position, Vector2(filled.size.x, filled.size.y * 0.45))
		bar.draw_rect(shine, Color(1.0, 1.0, 1.0, 0.18))
	for quarter in range(1, 4):
		var x := inner.position.x + inner.size.x * quarter / 4.0
		bar.draw_line(Vector2(x, inner.position.y), Vector2(x, inner.end.y), COLOR_TICK, 1.0)
