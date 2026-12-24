class_name BackpackWindow
extends CanvasLayer
## The inventory window: what the player has equipped on a canvas gear mat on the left (main guns,
## pistol, armor and helmet), then the open backpack (and an open crate beside it) seen from the
## side. Items lie on the containers' bottoms and can be dragged, pushed and turned; the
## push preview runs as 2D physics in its own little world, where only the bottom is solid (the
## walls at the window edges just keep items on screen).
##
## Moves:
## - Drag an item around, or from one container into the other.
## - Drag it onto an empty equipment slot it fits, or from a slot into a container or another slot.
## - Let go of it outside the window to drop it on the ground.
##
## The preview is kept apart from the confirmed state. Once everything stops moving and the
## preview fits, it's sent to the server as one move request (InventoryService). The status dot
## is red while it waits, green when the server accepts, grey once nothing is unconfirmed. A
## refused move snaps back to the confirmed state. Closing also goes back to the confirmed state.

signal close_requested

enum Status { CLEAN, EDITED, PENDING, ACCEPTED, REJECTED }

const PX_PER_CM := 4.5
## Room around the containers so items can stick out and be seen doing it.
const MARGIN_SIDE_CM := 8.0
const MARGIN_TOP_CM := 16.0
const MARGIN_BOTTOM_CM := 19.0
const GAP_CM := 12.0
## Everything counts as settled once it moves slower than this for SETTLE_SECONDS.
const SETTLE_SPEED_PX := 4.0
const SETTLE_SPIN := 0.05
const SETTLE_SECONDS := 0.3
## How hard a dragged item follows the mouse.
const DRAG_STIFFNESS := 18.0
const ROTATE_STEP_DEG := 5.0
const ITEM_FRICTION := 0.8
const ACCEPTED_SECONDS := 1.5
const REJECTED_SECONDS := 1.0
## Kept free at the bottom of the screen, so the window never covers the hotbar.
const HOTBAR_HEIGHT := 96.0
const GEAR_MAT: Texture2D = preload("res://assets/ui/field_kit/gear_mat.png")
const EQUIPMENT_SIZE := Vector2(230.0, 396.0)
## Where each equipment slot is sewn on the gear mat, in ItemContainer slot order.
const SLOT_RECTS: Array[Rect2] = [
	Rect2(12.0, 188.0, 206.0, 60.0),
	Rect2(12.0, 254.0, 206.0, 60.0),
	Rect2(12.0, 320.0, 130.0, 60.0),
	Rect2(60.0, 88.0, 110.0, 92.0),
	Rect2(75.0, 14.0, 80.0, 66.0),
]
## Pictures drawn behind each container. "inside" is where the container itself lies in the picture
## and "tag" the middle of its name tag, both in the picture's own "size".
const CONTAINER_ART: Dictionary[String, Dictionary] = {
	"backpack": {
		"texture": preload("res://assets/ui/field_kit/backpack.png"),
		"size": Vector2(510.0, 379.0),
		"inside": Rect2(30.0, 70.0, 450.0, 225.0),
		"tag": Vector2(255.0, 341.0),
	},
	"crate": {
		"texture": preload("res://assets/ui/field_kit/crate.png"),
		"size": Vector2(314.0, 238.0),
		"inside": Rect2(22.0, 10.0, 270.0, 180.0),
		"tag": Vector2(157.0, 212.0),
	},
}
const TAG_SIZE := Vector2(170.0, 30.0)
## How far a picture may be stretched out of shape to fill its item's space.
const MAX_ICON_STRETCH := 1.25
## Items smaller than this are too small to have their name written on them.
const MIN_NAME_WIDTH_PX := 50.0

## The space an item takes up, drawn faintly behind its picture.
const COLOR_ITEM := Color(0.05, 0.05, 0.03, 0.22)
const COLOR_ITEM_EDGE := Color(0.93, 0.9, 0.78, 0.28)
const COLOR_GREY := Color(0.55, 0.55, 0.55)
const COLOR_RED := Color(0.85, 0.2, 0.2)
const COLOR_GREEN := Color(0.25, 0.8, 0.3)
const COLOR_PROBLEM := Color(1.0, 0.45, 0.4)

var service: InventoryService
var hotbar: ItemContainer
var backpack: SpatialContainer
var crate: LootCrate
## The containers shown: [{"key": "backpack"/"crate", "container", "origin_px" (top-left)}].
var areas: Array[Dictionary] = []
var floor_y_px: float = 0.0

## Every item in the window, from the confirmed state: instance id -> its data.
var known_items: Dictionary[int, ItemStack] = {}
## Instance id -> the body standing for that item in the preview.
var bodies: Dictionary[int, RigidBody2D] = {}
## Instance id per equipment slot in the preview (0 = empty).
var preview_hotbar: Array[int] = []
var preview_problem: String = ""

var dragged: RigidBody2D
var drag_offset: Vector2 = Vector2.ZERO
var drag_target: Vector2 = Vector2.ZERO
## Where every body was when the drag started: instance id -> its transform.
var drag_start_poses: Dictionary[int, Transform2D] = {}
## A drag that started on an equipment slot: that slot's index, or -1.
var slot_drag: int = -1
var settling: bool = false
var still_seconds: float = 0.0
## Bodies stay frozen until the player first grabs something, so opening the window never
## nudges anything.
var physics_awake: bool = false
## Rebuild from the confirmed state at the next quiet moment.
var needs_rebuild: bool = false
var pending_request: int = 0
var status: Status = Status.CLEAN
var status_seconds: float = 0.0
var status_reason: String = ""

var panel: PanelContainer
## Shows the preview world, drawn at screen resolution.
var view_container: TextureRect
var view: SubViewport
var world_root: Node2D
var items_root: Node2D
var title_label: Label
var status_dot: Panel
var status_label: Label
var problem_label: Label
var slot_panels: Array[PanelContainer] = []
var slot_labels: Array[Label] = []
var slot_icons: Array[TextureRect] = []
var slot_captions: Array[Label] = []
var ghost: Label


func _ready() -> void:
	layer = 6
	visible = false
	build_window()
	get_viewport().size_changed.connect(update_view_resolution)


func is_open() -> bool:
	return visible


func get_crate_id() -> String:
	return crate.get_crate_id() if crate != null else ""


## Opens on the player's equipment and backpack, plus a crate if one is given.
func open(player_hotbar: ItemContainer, player_backpack: SpatialContainer, inventory_service: InventoryService, open_crate: LootCrate = null) -> void:
	if player_backpack == null or player_hotbar == null:
		return
	disconnect_sources()
	hotbar = player_hotbar
	backpack = player_backpack
	service = inventory_service
	crate = open_crate
	connect_sources()
	visible = true
	pending_request = 0
	set_status(Status.CLEAN)
	title_label.text = "Inventory" if crate == null else "Inventory and %s" % crate.display_name.to_lower()
	rebuild_from_confirmed()


## Throws the preview away: the confirmed state is what's left.
func close() -> void:
	visible = false
	dragged = null
	end_slot_drag()
	clear_bodies()
	disconnect_sources()
	crate = null
	pending_request = 0


func connect_sources() -> void:
	backpack.layout_changed.connect(_on_confirmed_changed)
	hotbar.slots_changed.connect(_on_slots_changed)
	if crate != null:
		crate.storage.layout_changed.connect(_on_confirmed_changed)
	if service != null:
		service.move_result_received.connect(_on_move_result)


func disconnect_sources() -> void:
	if backpack != null and backpack.layout_changed.is_connected(_on_confirmed_changed):
		backpack.layout_changed.disconnect(_on_confirmed_changed)
	if hotbar != null and hotbar.slots_changed.is_connected(_on_slots_changed):
		hotbar.slots_changed.disconnect(_on_slots_changed)
	if crate != null and is_instance_valid(crate) and crate.storage.layout_changed.is_connected(_on_confirmed_changed):
		crate.storage.layout_changed.disconnect(_on_confirmed_changed)
	if service != null and service.move_result_received.is_connected(_on_move_result):
		service.move_result_received.disconnect(_on_move_result)


# --- Coordinates -------------------------------------------------------------------------------

## Container centimetres (y up from its bottom) to preview pixels (y down).
func cm_to_px(area: Dictionary, point_cm: Vector2) -> Vector2:
	var origin: Vector2 = area.origin_px
	return Vector2(origin.x + point_cm.x * PX_PER_CM, floor_y_px - point_cm.y * PX_PER_CM)


func px_to_cm(area: Dictionary, point_px: Vector2) -> Vector2:
	var origin: Vector2 = area.origin_px
	return Vector2((point_px.x - origin.x) / PX_PER_CM, (floor_y_px - point_px.y) / PX_PER_CM)


## Lays the shown containers out side by side, bottoms on one line.
func layout_areas() -> Vector2:
	areas.clear()
	var containers: Array[Dictionary] = [{"key": "backpack", "container": backpack}]
	if crate != null:
		containers.append({"key": "crate", "container": crate.storage})
	var tallest := 0.0
	for entry in containers:
		tallest = maxf(tallest, (entry.container as SpatialContainer).size_cm.y)
	floor_y_px = (MARGIN_TOP_CM + tallest) * PX_PER_CM
	var x_cm := MARGIN_SIDE_CM
	for entry in containers:
		var size_cm: Vector2 = (entry.container as SpatialContainer).size_cm
		entry["origin_px"] = Vector2(x_cm * PX_PER_CM, floor_y_px - size_cm.y * PX_PER_CM)
		areas.append(entry)
		x_cm += size_cm.x + GAP_CM
	x_cm += MARGIN_SIDE_CM - GAP_CM
	return Vector2(x_cm * PX_PER_CM, floor_y_px + MARGIN_BOTTOM_CM * PX_PER_CM)


# --- Building ----------------------------------------------------------------------------------

func build_window() -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.offset_bottom = -HOTBAR_HEIGHT
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	panel = PanelContainer.new()
	var panel_style := StyleBoxFlat.new()
	# Lets the game show through, but still marks where "outside the window" starts.
	panel_style.bg_color = Color(0.05, 0.05, 0.04, 0.6)
	panel_style.set_content_margin_all(10.0)
	panel_style.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	var paper := PanelContainer.new()
	paper.add_theme_stylebox_override("panel", FieldKit.create_paper_style(FieldKit.PAPER_STRIP, 16.0, 6.0))
	paper.add_child(header)
	column.add_child(paper)
	title_label = Label.new()
	title_label.add_theme_font_override("font", FieldKit.FONT_TITLE)
	title_label.add_theme_font_size_override("font_size", 22)
	title_label.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_label)
	status_dot = Panel.new()
	status_dot.custom_minimum_size = Vector2(12.0, 12.0)
	status_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(status_dot)
	status_label = Label.new()
	status_label.add_theme_font_size_override("font_size", 14)
	status_label.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	header.add_child(status_label)
	var reset_button := Button.new()
	reset_button.text = "Reset"
	reset_button.focus_mode = Control.FOCUS_NONE
	FieldKit.style_paper_button(reset_button)
	reset_button.pressed.connect(func() -> void:
		if pending_request == 0:
			rebuild_from_confirmed()
			set_status(Status.CLEAN)
	)
	header.add_child(reset_button)
	var close_button := Button.new()
	close_button.text = "Close"
	close_button.focus_mode = Control.FOCUS_NONE
	FieldKit.style_paper_button(close_button)
	close_button.pressed.connect(func() -> void: close_requested.emit())
	header.add_child(close_button)

	view_container = TextureRect.new()
	view_container.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view_container.mouse_filter = Control.MOUSE_FILTER_STOP
	view_container.gui_input.connect(_on_view_input)
	view_container.mouse_exited.connect(_on_view_mouse_exited)
	view_container.size_flags_vertical = Control.SIZE_SHRINK_END
	var body_row := HBoxContainer.new()
	body_row.add_theme_constant_override("separation", 10)
	column.add_child(body_row)
	body_row.add_child(build_equipment())
	body_row.add_child(view_container)
	view = SubViewport.new()
	view.world_2d = World2D.new()
	view.transparent_bg = true
	view.handle_input_locally = false
	view.size_2d_override_stretch = true
	view_container.add_child(view)
	view_container.texture = view.get_texture()
	world_root = Node2D.new()
	world_root.name = "World"
	view.add_child(world_root)

	problem_label = Label.new()
	problem_label.add_theme_font_size_override("font_size", 14)
	problem_label.add_theme_color_override("font_color", COLOR_PROBLEM)
	column.add_child(problem_label)
	var hint := Label.new()
	hint.text = "Drag to move and push  ·  Wheel while dragging to turn  ·  Drag onto a slot to equip  ·  Let go outside to drop"
	FieldKit.style_light_text(hint, 12)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)

	ghost = Label.new()
	ghost.visible = false
	FieldKit.style_tag(ghost, 13)
	add_child(ghost)


## The gear mat with the equipment slots on it.
func build_equipment() -> Control:
	var equipment := Control.new()
	equipment.name = "Equipment"
	equipment.custom_minimum_size = EQUIPMENT_SIZE
	equipment.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var mat := FieldKit.create_icon(GEAR_MAT)
	mat.name = "GearMat"
	mat.size = EQUIPMENT_SIZE
	equipment.add_child(mat)
	for index in range(SLOT_RECTS.size()):
		var slot := PanelContainer.new()
		slot.position = SLOT_RECTS[index].position
		slot.size = SLOT_RECTS[index].size
		slot.custom_minimum_size = SLOT_RECTS[index].size
		slot.mouse_filter = Control.MOUSE_FILTER_STOP
		slot.gui_input.connect(_on_slot_input.bind(index))
		var icon := FieldKit.create_icon()
		slot.add_child(icon)
		var caption := Label.new()
		caption.text = ItemContainer.SLOT_NAMES[index]
		FieldKit.style_light_text(caption, 11)
		caption.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		slot.add_child(caption)
		var slot_label := Label.new()
		FieldKit.style_tag(slot_label, 11)
		slot_label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		slot_label.size_flags_vertical = Control.SIZE_SHRINK_END
		slot.add_child(slot_label)
		equipment.add_child(slot)
		slot_panels.append(slot)
		slot_labels.append(slot_label)
		slot_icons.append(icon)
		slot_captions.append(caption)
	return equipment


## Draws the preview at the real screen resolution, so pictures stay sharp in a scaled-up window.
func update_view_resolution() -> void:
	var size_px := view_container.custom_minimum_size
	if size_px == Vector2.ZERO:
		return
	var screen_scale := maxf(get_viewport().get_screen_transform().get_scale().x, 1.0)
	view.size_2d_override = Vector2i(size_px.ceil())
	view.size = Vector2i((size_px * screen_scale).ceil())


## The static parts: container outlines, the solid bottom, and the window-edge walls.
func build_world() -> void:
	for child in world_root.get_children():
		world_root.remove_child(child)
		child.queue_free()
	var size_px := layout_areas()
	view_container.custom_minimum_size = size_px
	update_view_resolution()
	for area in areas:
		add_container_art(area)
	# One bottom across the whole window, so items pushed past the sides still rest on it.
	add_wall(Rect2(Vector2(0.0, floor_y_px), Vector2(size_px.x, MARGIN_BOTTOM_CM * PX_PER_CM + 50.0)))
	add_wall(Rect2(Vector2(-50.0, -200.0), Vector2(50.0, size_px.y + 400.0)))
	add_wall(Rect2(Vector2(size_px.x, -200.0), Vector2(50.0, size_px.y + 400.0)))
	add_wall(Rect2(Vector2(0.0, -50.0), Vector2(size_px.x, 50.0)))
	items_root = Node2D.new()
	items_root.name = "Items"
	world_root.add_child(items_root)


## The backpack or crate picture, stretched so its inside covers the container exactly.
func add_container_art(area: Dictionary) -> void:
	var container: SpatialContainer = area.container
	var art := CONTAINER_ART[area.key]
	var inside: Rect2 = art.inside
	var art_scale := container.size_cm * PX_PER_CM / inside.size
	var top_left: Vector2 = area.origin_px - inside.position * art_scale
	var picture := FieldKit.create_icon(art.texture)
	picture.stretch_mode = TextureRect.STRETCH_SCALE
	picture.position = top_left
	picture.size = art.size * art_scale
	world_root.add_child(picture)
	var caption := Label.new()
	caption.text = "%s  %d × %d cm" % [
		"Backpack" if area.key == "backpack" else crate.display_name,
		roundi(container.size_cm.x), roundi(container.size_cm.y),
	]
	caption.add_theme_stylebox_override("normal", FieldKit.create_paper_style(FieldKit.PAPER_TAG, 8.0, 2.0))
	caption.add_theme_font_size_override("font_size", 13)
	caption.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.size = TAG_SIZE
	caption.position = top_left + art.tag * art_scale - TAG_SIZE * 0.5
	world_root.add_child(caption)


func add_wall(rect: Rect2) -> void:
	var wall := StaticBody2D.new()
	wall.position = rect.get_center()
	var shape := CollisionShape2D.new()
	var box := RectangleShape2D.new()
	box.size = rect.size
	shape.shape = box
	wall.add_child(shape)
	world_root.add_child(wall)


func make_body(instance_id: int, center_px: Vector2, body_rotation: float) -> RigidBody2D:
	var stack: ItemStack = known_items[instance_id]
	var size_cm := SpatialItem.size_of(stack.item_id)
	var size_px := size_cm * PX_PER_CM
	var body := RigidBody2D.new()
	body.name = "Item_%d" % instance_id
	body.set_meta("instance_id", instance_id)
	body.position = center_px
	body.rotation = body_rotation
	var material := PhysicsMaterial.new()
	material.friction = ITEM_FRICTION
	material.bounce = 0.0
	body.physics_material_override = material
	body.mass = maxf(size_cm.x * size_cm.y / 100.0, 0.2)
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
	# In the tree before the name tag is measured, or it's measured with the wrong font size.
	items_root.add_child(body)
	var edge := Line2D.new()
	edge.width = 1.0
	edge.default_color = COLOR_ITEM_EDGE
	edge.closed = true
	edge.points = outline
	body.add_child(edge)
	var texture := FieldKit.get_item_icon(stack.item_id)
	if texture != null:
		var icon := FieldKit.create_icon(texture)
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		icon.size = get_icon_size(texture.get_size(), size_px)
		# Lying on the bottom of its space, so it doesn't seem to float.
		icon.position = Vector2(-icon.size.x * 0.5, half.y - icon.size.y)
		body.add_child(icon)
	var text := get_item_text(stack) if texture == null else get_tag_text(stack, size_px)
	if not text.is_empty():
		var label := Label.new()
		label.text = text
		FieldKit.style_tag(label, 9 if minf(size_px.x, size_px.y) < 50.0 else 11)
		body.add_child(label)
		label.size = label.get_combined_minimum_size()
		label.position = Vector2(-label.size.x * 0.5, half.y - label.size.y - 1.0)
	bodies[instance_id] = body
	return body


## As large as fits in `space`, stretched a little when its shape differs.
static func get_icon_size(picture: Vector2, space: Vector2) -> Vector2:
	var fitted := picture * minf(space.x / picture.x, space.y / picture.y)
	return (fitted * MAX_ICON_STRETCH).min(space)


## What's written on an item in a container. Small ones only show how many there are (their full
## name shows under the mouse), but ammo boxes all look alike, so those always name the round.
static func get_tag_text(stack: ItemStack, size_px: Vector2) -> String:
	var item := ItemRegistry.get_item(stack.item_id)
	var is_ammo := item != null and item.kind == ItemDefinition.Kind.AMMO
	if is_ammo or size_px.x >= MIN_NAME_WIDTH_PX:
		return get_item_text(stack)
	return "×%d" % stack.count if stack.count > 1 else ""


static func get_item_text(stack: ItemStack) -> String:
	var text := ItemRegistry.get_display_name(stack.item_id)
	if stack.count > 1:
		text += " ×%d" % stack.count
	var maximum_durability := ArmorComponent.get_item_maximum_durability(stack.item_id)
	if maximum_durability > 0.0:
		text += "\n%d/%d" % [ceili(ArmorComponent.get_item_durability(stack.item_id, stack.state)), roundi(maximum_durability)]
	return text


func clear_bodies() -> void:
	for body in bodies.values():
		if is_instance_valid(body):
			body.get_parent().remove_child(body)
			body.queue_free()
	bodies.clear()


## Shows the confirmed state again, dropping any preview.
func rebuild_from_confirmed() -> void:
	if backpack == null:
		return
	needs_rebuild = false
	dragged = null
	end_slot_drag()
	settling = false
	physics_awake = false
	clear_bodies()
	known_items.clear()
	build_world()
	for area in areas:
		for item in (area.container as SpatialContainer).items:
			known_items[item.instance_id] = ItemStack.new(item.item_id, item.count, item.state, item.instance_id)
			# Screen y points down, so a counter-clockwise turn is a negative rotation here.
			make_body(item.instance_id, cm_to_px(area, item.get_center_cm()), -item.get_angle())
	preview_hotbar.clear()
	for index in range(hotbar.slots.size()):
		var instance_id := hotbar.get_slot_instance_id(index)
		if not hotbar.get_slot_item(index).is_empty():
			known_items[instance_id] = hotbar.get_slot_stack(index)
		preview_hotbar.append(instance_id if not hotbar.get_slot_item(index).is_empty() else 0)
	preview_problem = ""
	update_hotbar_row()
	update_problem()


func update_hotbar_row() -> void:
	for index in range(slot_panels.size()):
		var instance_id := preview_hotbar[index] if index < preview_hotbar.size() else 0
		var style := StyleBoxFlat.new()
		# The slot itself is part of the gear mat picture.
		style.bg_color = Color.TRANSPARENT
		style.set_content_margin_all(5.0)
		if can_place_dragged(index):
			style.bg_color = Color(COLOR_GREEN, 0.15)
			style.border_color = COLOR_GREEN
			style.set_border_width_all(2)
		style.set_corner_radius_all(6)
		slot_panels[index].add_theme_stylebox_override("panel", style)
		var filled := instance_id != 0 and known_items.has(instance_id)
		slot_labels[index].text = get_item_text(known_items[instance_id]) if filled else ""
		slot_labels[index].visible = filled
		slot_icons[index].texture = FieldKit.get_item_icon(known_items[instance_id].item_id) if filled else null
		slot_captions[index].visible = not filled


## The item being dragged right now, from a container or a slot (0 = none).
func get_dragged_instance() -> int:
	if dragged != null:
		return int(dragged.get_meta("instance_id"))
	return preview_hotbar[slot_drag] if slot_drag >= 0 and slot_drag < preview_hotbar.size() else 0


func slot_accepts(index: int, instance_id: int) -> bool:
	return known_items.has(instance_id) and ItemContainer.accepts_item(index, known_items[instance_id].item_id)


## Whether letting go over this slot now would put the dragged item in it.
func can_place_dragged(index: int) -> bool:
	var instance_id := get_dragged_instance()
	if instance_id == 0 or index == slot_drag or index >= preview_hotbar.size() or not slot_accepts(index, instance_id):
		return false
	return preview_hotbar[index] == 0 or (slot_drag >= 0 and slot_accepts(slot_drag, preview_hotbar[index]))


func show_ghost(instance_id: int) -> void:
	ghost.text = get_item_text(known_items[instance_id])
	ghost.reset_size()
	ghost.position = get_mouse() + Vector2(12.0, 8.0)
	ghost.visible = true


# --- Input -------------------------------------------------------------------------------------

func is_busy() -> bool:
	return pending_request != 0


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
		# The item itself can't leave the view; its name follows the mouse out.
		if view_container.get_global_rect().has_point(get_mouse()):
			ghost.visible = false
		else:
			show_ghost(get_dragged_instance())
		view_container.accept_event()
	elif event is InputEventMouseMotion and slot_drag < 0:
		var hovered := get_body_at((event as InputEventMouseMotion).position)
		if hovered != null:
			show_ghost(int(hovered.get_meta("instance_id")))
		else:
			ghost.visible = false


func _on_view_mouse_exited() -> void:
	if get_dragged_instance() == 0:
		ghost.visible = false


func get_body_at(point_px: Vector2) -> RigidBody2D:
	var query := PhysicsPointQueryParameters2D.new()
	query.position = point_px
	for hit in view.world_2d.direct_space_state.intersect_point(query, 8):
		var body := hit.collider as RigidBody2D
		if body != null and body.has_meta("instance_id"):
			return body
	return null


func start_drag(point_px: Vector2) -> void:
	if is_busy():
		return
	var body := get_body_at(point_px)
	if body == null:
		return
	wake_physics()
	ghost.visible = false
	dragged = body
	drag_start_poses.clear()
	for instance_id in bodies:
		drag_start_poses[instance_id] = bodies[instance_id].transform
	drag_offset = point_px - body.global_position
	drag_target = point_px
	body.gravity_scale = 0.0
	body.lock_rotation = true
	update_hotbar_row()


func end_drag() -> void:
	if dragged == null:
		return
	var body := dragged
	dragged = null
	var instance_id := int(body.get_meta("instance_id"))
	var mouse := get_mouse()
	var slot := get_slot_at(mouse)
	ghost.visible = false
	update_hotbar_row()
	if slot >= 0:
		# Equipping (or missing the right slot) isn't rearranging: whatever got pushed on the way out
		# goes back to where it was.
		restore_drag_start()
		if preview_hotbar[slot] == 0 and slot_accepts(slot, instance_id):
			# Equipped: the body leaves the preview world.
			remove_body(instance_id)
			preview_hotbar[slot] = instance_id
			update_hotbar_row()
		start_settling()
		return
	if not panel.get_global_rect().has_point(mouse):
		drop_item(instance_id)
		return
	body.gravity_scale = 1.0
	body.lock_rotation = false
	body.linear_velocity = Vector2.ZERO
	body.sleeping = false
	start_settling()


## Puts every body back where it was when the drag started, at rest.
func restore_drag_start() -> void:
	for instance_id in drag_start_poses:
		if not bodies.has(instance_id):
			continue
		var pose := drag_start_poses[instance_id]
		remove_body(instance_id)
		make_body(instance_id, pose.origin, pose.get_rotation())


func remove_body(instance_id: int) -> void:
	var body := bodies[instance_id]
	bodies.erase(instance_id)
	body.get_parent().remove_child(body)
	body.queue_free()


func _on_slot_input(event: InputEvent, index: int) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if not is_busy() and index < preview_hotbar.size() and preview_hotbar[index] != 0:
				slot_drag = index
				show_ghost(preview_hotbar[index])
				update_hotbar_row()
		elif slot_drag >= 0:
			finish_slot_drag()
		slot_panels[index].accept_event()
	elif event is InputEventMouseMotion and slot_drag >= 0:
		ghost.position = get_mouse() + Vector2(12.0, 8.0)


func finish_slot_drag() -> void:
	var from := slot_drag
	var instance_id := preview_hotbar[from]
	var mouse := get_mouse()
	var target := get_slot_at(mouse)
	var fits := target >= 0 and can_place_dragged(target)
	end_slot_drag()
	update_hotbar_row()
	if target >= 0:
		if not fits:
			return
		# Swap the two slots.
		preview_hotbar[from] = preview_hotbar[target]
		preview_hotbar[target] = instance_id
		update_hotbar_row()
		read_preview()
		return
	var view_rect := view_container.get_global_rect()
	if view_rect.has_point(mouse):
		wake_physics()
		preview_hotbar[from] = 0
		update_hotbar_row()
		make_body(instance_id, mouse - view_rect.position, 0.0)
		start_settling()
		return
	if not panel.get_global_rect().has_point(mouse):
		drop_item(instance_id)


func end_slot_drag() -> void:
	slot_drag = -1
	if ghost != null:
		ghost.visible = false


func get_mouse() -> Vector2:
	return panel.get_viewport().get_mouse_position()


func get_slot_at(point: Vector2) -> int:
	for index in range(slot_panels.size()):
		if slot_panels[index].get_global_rect().has_point(point):
			return index
	return -1


## Let go outside the window: ask the server to put the item on the ground.
func drop_item(instance_id: int) -> void:
	if service == null:
		needs_rebuild = true
		return
	pending_request = service.send_drop(instance_id)
	set_status(Status.PENDING)


func wake_physics() -> void:
	if physics_awake:
		return
	physics_awake = true
	for body in bodies.values():
		body.freeze = false
		body.sleeping = false


func start_settling() -> void:
	settling = true
	still_seconds = 0.0
	set_status(Status.EDITED)


# --- Physics and settling ----------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not visible or not physics_awake:
		return
	if dragged != null:
		dragged.linear_velocity = (drag_target - drag_offset - dragged.global_position) * DRAG_STIFFNESS
		dragged.angular_velocity = 0.0
		settling = true
		still_seconds = 0.0
		if status != Status.EDITED:
			set_status(Status.EDITED)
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


func _process(delta: float) -> void:
	if not visible:
		return
	if needs_rebuild and dragged == null and slot_drag < 0 and not settling and not is_busy():
		rebuild_from_confirmed()
	if status == Status.ACCEPTED or status == Status.REJECTED:
		status_seconds -= delta
		if status_seconds <= 0.0:
			set_status(Status.EDITED if has_edits() else Status.CLEAN)


## Everything stopped: read the preview back, check it, and send it if it fits.
func read_preview() -> void:
	var proposals := build_proposals()
	update_problem()
	if not has_edits():
		set_status(Status.CLEAN)
		return
	if not preview_problem.is_empty() or service == null:
		set_status(Status.EDITED)
		return
	pending_request = service.send_move(proposals)
	set_status(Status.PENDING)


## The preview as a move request. Also sets `preview_problem` ("" when everything fits).
func build_proposals() -> Array:
	preview_problem = ""
	var layouts: Dictionary[String, Array] = {}
	for area in areas:
		layouts[area.key] = [] as Array[SpatialItem]
	for instance_id in bodies:
		var body: RigidBody2D = bodies[instance_id]
		var stack: ItemStack = known_items[instance_id]
		var best_key := ""
		var best_fraction := -1.0
		var best_item: SpatialItem = null
		for area in areas:
			var item := SpatialItem.new(instance_id, stack.item_id, stack.count, stack.state)
			item.set_transform_cm(px_to_cm(area, body.global_position), -body.rotation)
			var fraction := SpatialGeometry.inside_fraction(item.get_corners(), (area.container as SpatialContainer).size_cm)
			if fraction > best_fraction:
				best_fraction = fraction
				best_key = area.key
				best_item = item
		(layouts[best_key] as Array).append(best_item)
	var proposals: Array = []
	for area in areas:
		var container: SpatialContainer = area.container
		var layout: Array[SpatialItem] = []
		layout.assign(layouts[area.key])
		if preview_problem.is_empty():
			preview_problem = container.validate_layout(layout)
		var placements: Array = []
		for item in layout:
			placements.append({"instance_id": item.instance_id, "x": item.position_mm.x, "y": item.position_mm.y, "rot": item.rotation_ddeg})
		var proposal := {"container": area.key, "revision": container.revision, "items": placements}
		if area.key == "crate":
			proposal["crate_id"] = crate.get_crate_id()
		proposals.append(proposal)
	proposals.append({"container": "hotbar", "slots": preview_hotbar.duplicate()})
	return proposals


## True when the preview differs from the confirmed state.
func has_edits() -> bool:
	if backpack == null:
		return false
	for index in range(preview_hotbar.size()):
		var confirmed := hotbar.get_slot_instance_id(index) if not hotbar.get_slot_item(index).is_empty() else 0
		if preview_hotbar[index] != confirmed:
			return true
	for instance_id in bodies:
		var body: RigidBody2D = bodies[instance_id]
		var found := false
		for area in areas:
			var confirmed_item := (area.container as SpatialContainer).get_item(instance_id)
			if confirmed_item == null:
				continue
			found = true
			var placed := confirmed_item.copy()
			placed.set_transform_cm(px_to_cm(area, body.global_position), -body.rotation)
			if not placed.same_placement(confirmed_item):
				return true
		if not found:
			return true
	return false


func update_problem() -> void:
	if not status_reason.is_empty() and status == Status.REJECTED:
		problem_label.text = "Not accepted: " + status_reason
	elif not preview_problem.is_empty() and has_edits():
		problem_label.text = "Doesn't fit: " + preview_problem
	else:
		problem_label.text = ""


func set_status(next: Status, reason: String = "") -> void:
	status = next
	status_reason = reason
	var color := COLOR_GREY
	var text := "no changes"
	match next:
		Status.EDITED:
			color = COLOR_RED
			text = "unconfirmed changes"
		Status.PENDING:
			color = COLOR_RED
			text = "saving…"
		Status.ACCEPTED:
			color = COLOR_GREEN
			text = "saved"
			status_seconds = ACCEPTED_SECONDS
		Status.REJECTED:
			color = COLOR_RED
			text = "not accepted"
			status_seconds = REJECTED_SECONDS
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(6)
	status_dot.add_theme_stylebox_override("panel", style)
	status_label.text = text
	update_problem()


func _on_move_result(request_id: int, accepted: bool, reason: String) -> void:
	if request_id != pending_request:
		return
	pending_request = 0
	# Accepted: the confirmed state now matches the preview (its syncs came first). Refused: it
	# snaps back. Either way, show the confirmed state.
	needs_rebuild = true
	set_status(Status.ACCEPTED if accepted else Status.REJECTED, reason)


func _on_confirmed_changed() -> void:
	needs_rebuild = true


func _on_slots_changed(_slots: Array[String]) -> void:
	needs_rebuild = true
