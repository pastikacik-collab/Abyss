class_name StaminaBar
extends Control
## The local player's stamina: a thin bar just above the body health figure (bottom right). Hidden
## while full; red while out of breath (no sprinting until it has filled back up some way).

const BAR_SIZE := Vector2(118.0, 6.0)
## Bottom right of the screen, right above the body health figure.
const OFFSET_RIGHT := -16.0
const OFFSET_BOTTOM := -264.0
const COLOR_FILL := FieldKit.COLOR_LIGHT_TEXT
const COLOR_EXHAUSTED := Color("c8452f")
const COLOR_BACK := Color(0.05, 0.05, 0.04, 0.6)

var stamina: StaminaComponent
var bar: ProgressBar
var fill_style: StyleBoxFlat


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	offset_left = OFFSET_RIGHT - BAR_SIZE.x
	offset_right = OFFSET_RIGHT
	offset_top = OFFSET_BOTTOM - BAR_SIZE.y
	offset_bottom = OFFSET_BOTTOM
	bar = ProgressBar.new()
	bar.name = "Bar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.set_anchors_preset(Control.PRESET_FULL_RECT)
	bar.max_value = 1.0
	bar.step = 0.001
	bar.show_percentage = false
	var back := StyleBoxFlat.new()
	back.bg_color = COLOR_BACK
	back.set_corner_radius_all(3)
	fill_style = StyleBoxFlat.new()
	fill_style.bg_color = COLOR_FILL
	fill_style.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("background", back)
	bar.add_theme_stylebox_override("fill", fill_style)
	add_child(bar)
	visible = false


## The local player's stamina, or null while there is none (dead, spectating).
func track(new_stamina: StaminaComponent) -> void:
	stamina = new_stamina


func _process(_delta: float) -> void:
	refresh()


func refresh() -> void:
	visible = is_instance_valid(stamina) and stamina.get_fraction() < 1.0
	if not visible:
		return
	bar.value = stamina.get_fraction()
	fill_style.bg_color = COLOR_EXHAUSTED if stamina.is_exhausted else COLOR_FILL
