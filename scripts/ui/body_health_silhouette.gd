extends Control
## The local player's health in the corner: a standing figure seen from behind (its left is
## your left) whose body parts turn
## from green through yellow to red as they lose health, and black once destroyed. A bleeding part
## has a blood drop on it, three for a heavy bleed. Worn body armor is a box on the thorax and a
## helmet a dome on the head, with the same colours (black once destroyed). The drop under the
## figure empties with the blood left. Hidden without a player.

const COLOR_FULL := Color(0.4, 0.58, 0.3)
const COLOR_HALF := Color(0.9, 0.66, 0.13)
const COLOR_LOW := Color(0.74, 0.12, 0.08)
const COLOR_DESTROYED := Color(0.06, 0.06, 0.05)
const COLOR_EDGE := FieldKit.COLOR_INK
## Around what is black or may be empty, which would be lost against a dark scene.
const COLOR_LIGHT_EDGE := Color(FieldKit.COLOR_LIGHT_TEXT, 0.8)
const COLOR_BLOOD := Color(0.6, 0.04, 0.03)
## Room between the edge of the control and what's drawn in it.
const MARGIN := Vector2(8.0, 10.0)
## The blood meter: a drop under the figure, with the litres next to it.
const METER_CENTER := Vector2(-46.0, 432.0)
const METER_RADIUS := 18.0
const METER_FONT_SIZE := 34
const METER_EDGE_SIZE := 14
const DROP_RADIUS := 8.0
## Worn body armor.
const ARMOR_RECT := Rect2(-29.0, 86.0, 58.0, 46.0)
## A worn helmet: a dome over the top of the head.
const HELMET_CENTER := Vector2(0.0, 30.0)
const HELMET_RADIUS := Vector2(27.0, 28.0)
## Where a part's blood drops sit.
const DROP_CENTERS: Dictionary[String, Vector2] = {
	"head": Vector2(0, 36), "torso": Vector2(0, 108), "stomach": Vector2(0, 168),
	"left_arm": Vector2(-65, 158), "right_arm": Vector2(65, 158),
	"left_leg": Vector2(-23, 262), "right_leg": Vector2(23, 262),
}
const DROP_SPACING := 21.0
## Limbs are too narrow for drops side by side; theirs go down the limb.
const LIMB_DROP_SPACING := 28.0
## The space the outlines below are drawn in: x from the middle line, y down from the top.
const DESIGN_SIZE := Vector2(176.0, 456.0)
const HEAD_CENTER := Vector2(0.0, 34.0)
const HEAD_RADIUS := Vector2(21.0, 27.0)
## Right half of the thorax and stomach, from the top edge round to the bottom edge, and the whole
## right arm and leg; the left side is their mirror image.
## Kept as separate constants: nested in a constant Dictionary the points come out corrupted.
const HALF_TORSO: PackedVector2Array = [
	Vector2(12, 67), Vector2(13, 73), Vector2(34, 82), Vector2(45, 87), Vector2(43, 112),
	Vector2(44, 139),
]
const RIGHT_ARM: PackedVector2Array = [
	Vector2(49, 88), Vector2(59, 101), Vector2(64, 128), Vector2(70, 160), Vector2(75, 192),
	Vector2(79, 214), Vector2(80, 230), Vector2(74, 241), Vector2(66, 236), Vector2(64, 216),
	Vector2(58, 190), Vector2(51, 160), Vector2(47, 132), Vector2(47, 110),
]
const HALF_STOMACH: PackedVector2Array = [
	Vector2(43, 145), Vector2(41, 160), Vector2(38, 184), Vector2(39, 190),
]
const RIGHT_LEG: PackedVector2Array = [
	Vector2(3, 196), Vector2(40, 196), Vector2(43, 212), Vector2(44, 250), Vector2(39, 292), Vector2(37, 330),
	Vector2(33, 356), Vector2(43, 368), Vector2(42, 375), Vector2(15, 375), Vector2(14, 352),
	Vector2(13, 310), Vector2(8, 262), Vector2(3, 226),
]

var health_component: HealthComponent
var bleeding_component: BleedingComponent
var armor_component: ArmorComponent


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


## Shows this component's body parts from now on; null hides the figure.
func track(health: HealthComponent, bleeding: BleedingComponent = null, armor: ArmorComponent = null) -> void:
	# A freed component compares equal to null, so also check the figure is not still showing it.
	if health == health_component and visible == (health != null):
		return
	if is_instance_valid(health_component):
		health_component.body_part_health_changed.disconnect(_on_body_part_health_changed)
	if is_instance_valid(bleeding_component):
		bleeding_component.bleeding_changed.disconnect(queue_redraw)
	if is_instance_valid(armor_component):
		armor_component.armor_changed.disconnect(queue_redraw)
	armor_component = armor
	if armor != null:
		armor.armor_changed.connect(queue_redraw)
	bleeding_component = bleeding
	if bleeding != null:
		bleeding.bleeding_changed.connect(queue_redraw)
	health_component = health
	visible = health != null
	if health != null:
		health.body_part_health_changed.connect(_on_body_part_health_changed)
	queue_redraw()


func _on_body_part_health_changed(_health: Dictionary, _maximums: Dictionary) -> void:
	queue_redraw()


static func get_part_color(health: float, maximum: float) -> Color:
	if health <= 0.0 or maximum <= 0.0:
		return COLOR_DESTROYED
	var ratio := clampf(health / maximum, 0.0, 1.0)
	if ratio >= 0.5:
		return COLOR_HALF.lerp(COLOR_FULL, (ratio - 0.5) * 2.0)
	return COLOR_LOW.lerp(COLOR_HALF, ratio * 2.0)


static func get_part_outline(part_name: String) -> PackedVector2Array:
	var points := PackedVector2Array()
	if part_name == "head":
		for step in range(32):
			points.append(HEAD_CENTER + Vector2.from_angle(TAU * step / 32.0) * HEAD_RADIUS)
		return points
	if part_name.ends_with("_arm") or part_name.ends_with("_leg"):
		var side := -1.0 if part_name.begins_with("left") else 1.0
		for point in (RIGHT_ARM if part_name.ends_with("_arm") else RIGHT_LEG):
			points.append(Vector2(point.x * side, point.y))
		return points
	var half := HALF_TORSO if part_name == "torso" else HALF_STOMACH
	points.append_array(half)
	for index in range(half.size() - 1, -1, -1):
		points.append(Vector2(-half[index].x, half[index].y))
	return points


func _draw() -> void:
	if not is_instance_valid(health_component):
		return
	var space := size - MARGIN * 2.0
	var fit := minf(space.x / DESIGN_SIZE.x, space.y / DESIGN_SIZE.y)
	draw_set_transform(Vector2(size.x * 0.5, MARGIN.y), 0.0, Vector2(fit, fit))
	var outlines: Dictionary[String, PackedVector2Array] = {}
	for part_name in HealthComponent.BODY_PART_NAMES:
		var closed := get_part_outline(part_name)
		closed.append(closed[0])
		outlines[part_name] = closed
	for part_name in HealthComponent.BODY_PART_NAMES:
		var color := get_part_color(
			float(health_component.body_part_health.get(part_name, 0.0)),
			float(health_component.body_part_maximums.get(part_name, 0.0))
		)
		draw_colored_polygon(get_part_outline(part_name), color)
		if color != COLOR_DESTROYED:
			draw_polyline(outlines[part_name], COLOR_EDGE, 2.5, true)
	# On top, so the neighbours' dark edges don't cover them.
	for part_name in HealthComponent.BODY_PART_NAMES:
		if float(health_component.body_part_health.get(part_name, 0.0)) <= 0.0:
			draw_polyline(outlines[part_name], COLOR_LIGHT_EDGE, 2.5, true)
	if is_instance_valid(armor_component):
		draw_armor("torso", get_armor_outline())
		draw_armor("head", get_helmet_outline())
	if is_instance_valid(bleeding_component):
		for part_name: String in bleeding_component.bleeds:
			draw_bleed(part_name, bleeding_component.get_severity(part_name))
		draw_blood_meter(bleeding_component.blood_liters, bleeding_component.maximum_blood_liters)


static func get_armor_outline() -> PackedVector2Array:
	return PackedVector2Array([
		ARMOR_RECT.position, Vector2(ARMOR_RECT.end.x, ARMOR_RECT.position.y),
		ARMOR_RECT.end, Vector2(ARMOR_RECT.position.x, ARMOR_RECT.end.y),
	])


static func get_helmet_outline() -> PackedVector2Array:
	var points := PackedVector2Array()
	for step in range(17):
		points.append(HELMET_CENTER + Vector2.from_angle(PI + PI * step / 16.0) * HELMET_RADIUS)
	return points


## Draws the armor worn on a part, if any, coloured by what it has left.
func draw_armor(part_name: String, outline: PackedVector2Array) -> void:
	if not armor_component.is_worn(part_name):
		return
	draw_colored_polygon(outline, get_part_color(armor_component.get_durability(part_name), armor_component.get_maximum_durability(part_name)))
	outline.append(outline[0])
	draw_polyline(outline, COLOR_EDGE, 4.0, true)


func draw_bleed(part_name: String, severity: BleedingComponent.Severity) -> void:
	var count := 3 if severity == BleedingComponent.Severity.HEAVY else 1
	var is_limb := part_name.ends_with("_arm") or part_name.ends_with("_leg")
	var step := Vector2(0.0, LIMB_DROP_SPACING) if is_limb else Vector2(DROP_SPACING, 0.0)
	for index in range(count):
		draw_drop(DROP_CENTERS[part_name] + step * (index - (count - 1) * 0.5))


## A drop with its round part at `center` and its tip two radii above it.
static func get_drop_outline(center: Vector2, radius: float) -> PackedVector2Array:
	var points := PackedVector2Array([center + Vector2(0.0, -radius * 2.0)])
	for step in range(25):
		points.append(center + Vector2.from_angle(deg_to_rad(-30.0 + 240.0 * step / 24.0)) * radius)
	return points


func draw_drop(center: Vector2) -> void:
	var points := get_drop_outline(center, DROP_RADIUS)
	draw_colored_polygon(points, COLOR_BLOOD)
	points.append(points[0])
	draw_polyline(points, FieldKit.COLOR_PAPER, 2.5, true)


## The part of the meter's drop that is below the blood level, `fraction` of its height.
static func get_meter_fill(fraction: float) -> Array[PackedVector2Array]:
	var height := METER_RADIUS * 3.0 * clampf(fraction, 0.0, 1.0)
	if height <= 0.0:
		return []
	var bottom := METER_CENTER.y + METER_RADIUS
	var left := METER_CENTER.x - METER_RADIUS - 1.0
	var right := METER_CENTER.x + METER_RADIUS + 1.0
	var level := PackedVector2Array([
		Vector2(left, bottom - height), Vector2(right, bottom - height), Vector2(right, bottom + 1.0), Vector2(left, bottom + 1.0),
	])
	return Geometry2D.intersect_polygons(get_drop_outline(METER_CENTER, METER_RADIUS), level)


func draw_blood_meter(liters: float, maximum: float) -> void:
	var outline := get_drop_outline(METER_CENTER, METER_RADIUS)
	for shape in get_meter_fill(liters / maximum if maximum > 0.0 else 0.0):
		draw_colored_polygon(shape, COLOR_BLOOD)
	outline.append(outline[0])
	draw_polyline(outline, COLOR_LIGHT_EDGE, 2.5, true)
	var baseline := Vector2(METER_CENTER.x + METER_RADIUS + 12.0, METER_CENTER.y + 8.0)
	var text := "%.1f L" % liters
	draw_string_outline(FieldKit.FONT_FIGURES, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, METER_FONT_SIZE, METER_EDGE_SIZE, FieldKit.COLOR_HUD_EDGE)
	draw_string(FieldKit.FONT_FIGURES, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, METER_FONT_SIZE, FieldKit.COLOR_LIGHT_TEXT)
