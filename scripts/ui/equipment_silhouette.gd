extends Control
## The dark standing figure behind the equipment slots in the inventory window. Drawn in code from
## half an outline, mirrored, and scaled to the control's size.

const COLOR_BODY := Color(0.2, 0.22, 0.23, 1.0)
const COLOR_EDGE := Color(0.34, 0.37, 0.38, 1.0)
## The space the outline below is drawn in: x from the middle line, y down from the top.
const DESIGN_SIZE := Vector2(230.0, 380.0)
const HEAD_CENTER := Vector2(0.0, 36.0)
const HEAD_RADIUS := Vector2(21.0, 27.0)
## Right half of the body, from the neck, round the arm and leg, to between the legs.
const HALF_OUTLINE: PackedVector2Array = [
	Vector2(11, 56), Vector2(13, 72), Vector2(34, 82), Vector2(50, 88), Vector2(59, 101),
	Vector2(64, 128), Vector2(70, 160), Vector2(75, 192), Vector2(79, 214), Vector2(80, 230),
	Vector2(74, 241), Vector2(66, 236), Vector2(64, 216), Vector2(58, 190), Vector2(51, 160),
	Vector2(45, 132), Vector2(41, 160), Vector2(38, 184), Vector2(43, 212), Vector2(44, 250),
	Vector2(39, 292), Vector2(37, 330), Vector2(33, 356), Vector2(43, 368), Vector2(42, 375),
	Vector2(15, 375), Vector2(14, 352), Vector2(13, 310), Vector2(8, 262), Vector2(3, 226),
]


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	var fit := minf(size.x / DESIGN_SIZE.x, size.y / DESIGN_SIZE.y)
	draw_set_transform(Vector2(size.x * 0.5, 0.0), 0.0, Vector2(fit, fit))
	var body := HALF_OUTLINE.duplicate()
	for index in range(HALF_OUTLINE.size() - 1, -1, -1):
		body.append(Vector2(-HALF_OUTLINE[index].x, HALF_OUTLINE[index].y))
	draw_shape(body)
	var head := PackedVector2Array()
	for step in range(32):
		head.append(HEAD_CENTER + Vector2.from_angle(TAU * step / 32.0) * HEAD_RADIUS)
	draw_shape(head)


func draw_shape(points: PackedVector2Array) -> void:
	draw_colored_polygon(points, COLOR_BODY)
	var closed := points.duplicate()
	closed.append(points[0])
	draw_polyline(closed, COLOR_EDGE, 1.5, true)
