class_name MedicalUseBar
extends CanvasLayer
## While the local player holds a medical item: what left click would do, and a progress bar while
## it is being used.

const BAR_SIZE := Vector2(260.0, 12.0)
const COLOR_FILL := Color(0.85, 0.9, 0.9)
const COLOR_BACK := Color(0.08, 0.08, 0.08, 0.75)
const BLEED_NAMES: Dictionary[int, String] = {
	BleedingComponent.Severity.LIGHT: "light bleeding",
	BleedingComponent.Severity.HEAVY: "heavy bleeding",
}

var item: MedicalItem
var label: Label
var bar: ProgressBar


func _ready() -> void:
	layer = 10
	visible = false
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.offset_top = -104.0
	box.offset_bottom = -104.0
	add_child(box)
	label = Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_constant_override("outline_size", 4)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.7))
	box.add_child(label)
	bar = ProgressBar.new()
	bar.custom_minimum_size = BAR_SIZE
	bar.max_value = 1.0
	bar.step = 0.001
	bar.show_percentage = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("fill", create_style(COLOR_FILL))
	bar.add_theme_stylebox_override("background", create_style(COLOR_BACK))
	box.add_child(bar)


static func create_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(3)
	return style


func bind_item(new_item: MedicalItem) -> void:
	item = new_item


func _process(_delta: float) -> void:
	visible = is_instance_valid(item) and item.get_definition() != null
	if not visible:
		return
	bar.value = item.get_progress()
	# See-through rather than hidden, so the label doesn't jump.
	bar.modulate.a = 1.0 if item.using else 0.0
	label.text = get_label_text(item)


static func get_label_text(medical: MedicalItem) -> String:
	var bleed_name: String = BLEED_NAMES.get(medical.get_definition().treats, "")
	if medical.using:
		return "Stopping %s  |  RMB cancel" % bleed_name
	return "LMB  stop %s" % bleed_name if medical.can_treat() else "No %s" % bleed_name
