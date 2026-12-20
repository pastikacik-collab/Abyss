class_name BackpackWindow
extends CanvasLayer
## The backpack, seen from the side: items lie on the bottom edge and can be dragged, pushed and
## turned. The push preview runs as 2D physics in its own little world; only the container's
## bottom is solid (the walls at the window edges just keep items on screen).
##
## The preview is kept apart from the confirmed layout (the SpatialContainer). Once everything
## stops moving, the preview is read back as a layout and checked with the same rules the server
## uses. Nothing is sent yet (that's Stage 3): closing, Reset, or a change from the server throws
## the preview away and shows the confirmed layout again.

signal close_requested

const PX_PER_CM := 6.0
## Room around the container so items can stick out and be seen doing it.
const MARGIN_SIDE_CM := 15.0
const MARGIN_TOP_CM := 20.0
const MARGIN_BOTTOM_CM := 4.0
## Everything counts as settled once it moves slower than this for SETTLE_SECONDS.
const SETTLE_SPEED_PX := 4.0
const SETTLE_SPIN := 0.05
const SETTLE_SECONDS := 0.3
## How hard a dragged item follows the mouse.
const DRAG_STIFFNESS := 18.0
const ROTATE_STEP_DEG := 5.0
const ITEM_FRICTION := 0.8

const COLOR_CONTAINER := Color(0.12, 0.13, 0.14, 0.95)
const COLOR_CONTAINER_EDGE := Color(0.75, 0.75, 0.75)
const COLOR_ITEM := Color(0.55, 0.5, 0.38)
const COLOR_ITEM_EDGE := Color(0.9, 0.85, 0.7)
const COLOR_STATUS_CLEAN := Color(0.55, 0.55, 0.55)
const COLOR_STATUS_EDITED := Color(0.85, 0.2, 0.2)
const COLOR_PROBLEM := Color(1.0, 0.45, 0.4)
const COLOR_OK := Color(0.6, 0.85, 0.6)

var container: SpatialContainer
## The last settled preview, as a layout. Equal to the confirmed layout until something moves.
var preview: Array[SpatialItem] = []
var preview_problem: String = ""
## Instance id -> the body standing for that item in the preview.
var bodies: Dictionary[int, RigidBody2D] = {}
var dragged: RigidBody2D
var drag_offset: Vector2 = Vector2.ZERO
var drag_target: Vector2 = Vector2.ZERO
var settling: bool = false
var still_seconds: float = 0.0
## Bodies stay frozen until the player first grabs something, so opening the window never
## nudges anything.
var physics_awake: bool = false

var view_container: SubViewportContainer
var view: SubViewport
var world_root: Node2D
var items_root: Node2D
var title_label: Label
var status_dot: Panel
var status_label: Label
var problem_label: Label


func _ready() -> void:
	layer = 6
	visible = false
	build_window()


func is_open() -> bool:
	return visible


func open(backpack: SpatialContainer) -> void:
	if backpack == null:
		return
	if container != backpack:
		if container != null and container.layout_changed.is_connected(_on_layout_changed):
			container.layout_changed.disconnect(_on_layout_changed)
		container = backpack
		container.layout_changed.connect(_on_layout_changed)
	visible = true
	rebuild_from_confirmed()


## Throws the preview away: the confirmed layout is what's left.
func close() -> void:
	visible = false
	dragged = null
	clear_bodies()
	preview.clear()


func get_viewport_size_px() -> Vector2:
	var size_cm := container.size_cm if container != null else Vector2(100.0, 50.0)
	return Vector2(size_cm.x + MARGIN_SIDE_CM * 2.0, size_cm.y + MARGIN_TOP_CM + MARGIN_BOTTOM_CM) * PX_PER_CM


func get_container_origin_px() -> Vector2:
	return Vector2(MARGIN_SIDE_CM, MARGIN_TOP_CM) * PX_PER_CM


## Container centimetres (y up from the bottom) to preview pixels (y down).
func cm_to_px(point_cm: Vector2) -> Vector2:
	var origin := get_container_origin_px()
	return Vector2(origin.x + point_cm.x * PX_PER_CM, origin.y + (container.size_cm.y - point_cm.y) * PX_PER_CM)


func px_to_cm(point_px: Vector2) -> Vector2:
	var origin := get_container_origin_px()
	return Vector2((point_px.x - origin.x) / PX_PER_CM, container.size_cm.y - (point_px.y - origin.y) / PX_PER_CM)


# --- Building ----------------------------------------------------------------------------------

func build_window() -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.05, 0.05, 0.06, 0.92)
	panel_style.set_content_margin_all(14.0)
	panel_style.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	panel.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	column.add_child(header)
	title_label = Label.new()
	title_label.text = "BACKPACK"
	title_label.add_theme_font_size_override("font_size", 18)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_label)
	status_dot = Panel.new()
	status_dot.custom_minimum_size = Vector2(12.0, 12.0)
	status_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(status_dot)
	status_label = Label.new()
	header.add_child(status_label)
	var reset_button := Button.new()
	reset_button.text = "Reset"
	reset_button.focus_mode = Control.FOCUS_NONE
	reset_button.pressed.connect(rebuild_from_confirmed)
	header.add_child(reset_button)
	var close_button := Button.new()
	close_button.text = "Close"
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.pressed.connect(func() -> void: close_requested.emit())
	header.add_child(close_button)

	view_container = SubViewportContainer.new()
	view_container.mouse_filter = Control.MOUSE_FILTER_STOP
	view_container.gui_input.connect(_on_view_input)
	column.add_child(view_container)
	view = SubViewport.new()
	view.world_2d = World2D.new()
	view.transparent_bg = true
	view.handle_input_locally = false
	view.physics_object_picking = false
	view_container.add_child(view)
	world_root = Node2D.new()
	world_root.name = "World"
	view.add_child(world_root)

	problem_label = Label.new()
	problem_label.add_theme_font_size_override("font_size", 14)
	column.add_child(problem_label)
	var hint := Label.new()
	hint.text = "Drag to move and push  ·  Mouse wheel while dragging to turn  ·  I / Esc to close"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	column.add_child(hint)


## The static parts: container outline, its solid bottom, and the window-edge walls.
func build_world() -> void:
	for child in world_root.get_children():
		world_root.remove_child(child)
		child.queue_free()
	items_root = Node2D.new()
	items_root.name = "Items"
	var size_px := get_viewport_size_px()
	view.size = Vector2i(size_px.ceil())
	view_container.custom_minimum_size = size_px
	var top_left := cm_to_px(Vector2(0.0, container.size_cm.y))
	var bottom_right := cm_to_px(Vector2(container.size_cm.x, 0.0))

	var fill := Polygon2D.new()
	fill.color = COLOR_CONTAINER
	fill.polygon = PackedVector2Array([top_left, Vector2(bottom_right.x, top_left.y), bottom_right, Vector2(top_left.x, bottom_right.y)])
	world_root.add_child(fill)
	var outline := Line2D.new()
	outline.width = 2.0
	outline.default_color = COLOR_CONTAINER_EDGE
	outline.closed = true
	outline.points = fill.polygon
	world_root.add_child(outline)

	# The bottom spans the whole window, so items pushed past the sides still rest on it.
	add_wall(Rect2(Vector2(0.0, bottom_right.y), Vector2(size_px.x, MARGIN_BOTTOM_CM * PX_PER_CM + 50.0)))
	add_wall(Rect2(Vector2(-50.0, -200.0), Vector2(50.0, size_px.y + 400.0)))
	add_wall(Rect2(Vector2(size_px.x, -200.0), Vector2(50.0, size_px.y + 400.0)))
	add_wall(Rect2(Vector2(0.0, -50.0), Vector2(size_px.x, 50.0)))
	world_root.add_child(items_root)

	var size_label := Label.new()
	size_label.text = "%d × %d cm" % [roundi(container.size_cm.x), roundi(container.size_cm.y)]
	size_label.position = top_left + Vector2(0.0, -20.0)
	size_label.add_theme_font_size_override("font_size", 12)
	size_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	world_root.add_child(size_label)


func add_wall(rect: Rect2) -> void:
	var wall := StaticBody2D.new()
	wall.position = rect.get_center()
	var shape := CollisionShape2D.new()
	var box := RectangleShape2D.new()
	box.size = rect.size
	shape.shape = box
	wall.add_child(shape)
	world_root.add_child(wall)


func make_body(item: SpatialItem) -> RigidBody2D:
	var size_px := item.get_size_cm() * PX_PER_CM
	var body := RigidBody2D.new()
	body.name = "Item_%d" % item.instance_id
	body.set_meta("instance_id", item.instance_id)
	body.position = cm_to_px(item.get_center_cm())
	# Screen y points down, so a counter-clockwise turn is a negative rotation here.
	body.rotation = -item.get_angle()
	var material := PhysicsMaterial.new()
	material.friction = ITEM_FRICTION
	material.bounce = 0.0
	body.physics_material_override = material
	body.mass = maxf(item.get_size_cm().x * item.get_size_cm().y / 100.0, 0.2)
	body.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	body.freeze = not physics_awake
	body.can_sleep = true
	var shape := CollisionShape2D.new()
	var box := RectangleShape2D.new()
	box.size = size_px
	shape.shape = box
	body.add_child(shape)

	var half := size_px * 0.5
	var outline := PackedVector2Array([-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)])
	var fill := Polygon2D.new()
	fill.color = COLOR_ITEM
	fill.polygon = outline
	body.add_child(fill)
	var edge := Line2D.new()
	edge.width = 1.5
	edge.default_color = COLOR_ITEM_EDGE
	edge.closed = true
	edge.points = outline
	body.add_child(edge)
	var label := Label.new()
	label.text = ItemRegistry.get_display_name(item.item_id)
	if item.count > 1:
		label.text += " ×%d" % item.count
	label.add_theme_font_size_override("font_size", 11 if minf(size_px.x, size_px.y) < 40.0 else 13)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size = size_px
	label.position = -half
	label.clip_text = true
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(label)
	return body


func clear_bodies() -> void:
	for body in bodies.values():
		if is_instance_valid(body):
			body.get_parent().remove_child(body)
			body.queue_free()
	bodies.clear()


## Shows the confirmed layout again, dropping any preview.
func rebuild_from_confirmed() -> void:
	if container == null:
		return
	dragged = null
	settling = false
	physics_awake = false
	clear_bodies()
	build_world()
	for item in container.items:
		var body := make_body(item)
		items_root.add_child(body)
		bodies[item.instance_id] = body
	preview = container.get_layout_copy()
	preview_problem = container.validate_layout(preview)
	update_status()


# --- Input and physics -------------------------------------------------------------------------

func _on_view_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT:
			if button.pressed:
				start_drag(button.position)
			else:
				end_drag()
			view_container.accept_event()
		elif dragged != null and button.pressed and button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var step := deg_to_rad(ROTATE_STEP_DEG) * (-1.0 if button.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0)
			dragged.rotation += step
			view_container.accept_event()
	elif event is InputEventMouseMotion and dragged != null:
		drag_target = (event as InputEventMouseMotion).position
		view_container.accept_event()


func start_drag(point_px: Vector2) -> void:
	var query := PhysicsPointQueryParameters2D.new()
	query.position = point_px
	var hits := view.world_2d.direct_space_state.intersect_point(query, 8)
	for hit in hits:
		var body := hit.collider as RigidBody2D
		if body != null and body.has_meta("instance_id"):
			wake_physics()
			dragged = body
			drag_offset = point_px - body.global_position
			drag_target = point_px
			body.gravity_scale = 0.0
			body.lock_rotation = true
			return


func end_drag() -> void:
	if dragged == null:
		return
	dragged.gravity_scale = 1.0
	dragged.lock_rotation = false
	dragged.linear_velocity = Vector2.ZERO
	dragged.sleeping = false
	dragged = null
	settling = true
	still_seconds = 0.0


func wake_physics() -> void:
	if physics_awake:
		return
	physics_awake = true
	for body in bodies.values():
		body.freeze = false
		body.sleeping = false


func _physics_process(delta: float) -> void:
	if not visible or not physics_awake:
		return
	if dragged != null:
		dragged.linear_velocity = (drag_target - drag_offset - dragged.global_position) * DRAG_STIFFNESS
		dragged.angular_velocity = 0.0
		settling = true
		still_seconds = 0.0
		mark_edited()
		return
	if not settling:
		return
	for body in bodies.values():
		if body.linear_velocity.length() > SETTLE_SPEED_PX or absf(body.angular_velocity) > SETTLE_SPIN:
			still_seconds = 0.0
			return
	still_seconds += delta
	if still_seconds >= SETTLE_SECONDS:
		settling = false
		read_preview()


## Everything stopped: the bodies' places become the preview layout, checked like the server would.
func read_preview() -> void:
	preview = get_settled_layout()
	preview_problem = container.validate_layout(preview)
	update_status()


func get_settled_layout() -> Array[SpatialItem]:
	var layout: Array[SpatialItem] = []
	for item in container.items:
		var body: RigidBody2D = bodies.get(item.instance_id)
		var placed := item.copy()
		if body != null:
			placed.set_transform_cm(px_to_cm(body.global_position), -body.rotation)
		layout.append(placed)
	return layout


## True when the preview puts something somewhere other than the confirmed layout.
func has_edits() -> bool:
	if container == null:
		return false
	for placed in preview:
		if not placed.same_placement(container.get_item(placed.instance_id)):
			return true
	return false


func mark_edited() -> void:
	set_status(true, "moving…")


func update_status() -> void:
	var edited := has_edits()
	set_status(edited, "unconfirmed changes" if edited else "no changes")
	if preview_problem.is_empty():
		problem_label.text = "Layout fits" if edited else ""
		problem_label.add_theme_color_override("font_color", COLOR_OK)
	else:
		problem_label.text = "Doesn't fit: " + preview_problem
		problem_label.add_theme_color_override("font_color", COLOR_PROBLEM)


func set_status(edited: bool, text: String) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_STATUS_EDITED if edited else COLOR_STATUS_CLEAN
	style.set_corner_radius_all(6)
	status_dot.add_theme_stylebox_override("panel", style)
	status_label.text = text


func _on_layout_changed() -> void:
	if visible:
		rebuild_from_confirmed()
