class_name ThrowChargeBar
extends CanvasLayer
## Shows how hard the local player's grenade throw will be while they hold right click, and
## turns red once the lever is gone and the grenade is cooking.

@export var charging_color: Color = Color(0.95, 0.8, 0.35, 1.0)
@export var full_color: Color = Color(0.4, 0.9, 0.4, 1.0)
@export var cooking_color: Color = Color(0.95, 0.3, 0.2, 1.0)

@onready var bar: ProgressBar = $Anchor/Box/Bar
@onready var label: Label = $Anchor/Box/Label

var thrower: GrenadeThrower
var fill_style: StyleBoxFlat


func _ready() -> void:
	visible = false
	# Own copy of the fill style, so changing its colour doesn't touch the scene's resource.
	var scene_fill := bar.get_theme_stylebox("fill") as StyleBoxFlat
	fill_style = scene_fill.duplicate() as StyleBoxFlat if scene_fill != null else StyleBoxFlat.new()
	bar.add_theme_stylebox_override("fill", fill_style)


func bind_thrower(new_thrower: GrenadeThrower) -> void:
	thrower = new_thrower


func _process(_delta: float) -> void:
	var showing := is_instance_valid(thrower) and thrower.winding
	visible = showing
	if not showing:
		return
	var charge := thrower.get_charge()
	bar.value = charge
	label.text = get_label_text(charge, thrower.lever_released)
	fill_style.bg_color = get_fill_color(charge, thrower.lever_released)


static func get_label_text(charge: float, lever_released: bool) -> String:
	var text := "THROW %d%%" % roundi(clampf(charge, 0.0, 1.0) * 100.0)
	return text + "  |  COOKING" if lever_released else text


func get_fill_color(charge: float, lever_released: bool) -> Color:
	if lever_released:
		return cooking_color
	return full_color if charge >= 1.0 else charging_color
