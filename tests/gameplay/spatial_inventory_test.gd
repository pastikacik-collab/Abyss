extends "res://tests/test_case.gd"
## The spatial backpack: rotated-rectangle geometry, layout rules, the container's bookkeeping,
## and the starting loadout.

const CONTAINER := Vector2(100.0, 50.0)


func run_tests() -> Variant:
	use_server_peer()
	test_corners_and_area()
	test_inside_fraction()
	test_overlap()
	test_validate_layout()
	await test_stacking_settles_valid()
	test_quantizing()
	test_container_items()
	test_apply_layout()
	test_sync_data()
	await test_player_backpack()
	test_item_pictures()
	await test_backpack_window()
	return true


func box(instance_id: int, center_cm: Vector2, angle_deg: float = 0.0, item_id: String = "ammo_556") -> SpatialItem:
	var item := SpatialItem.new(instance_id, item_id, 30)
	item.set_transform_cm(center_cm, deg_to_rad(angle_deg))
	return item


func test_corners_and_area() -> void:
	var square := SpatialGeometry.corners(Vector2(5.0, 5.0), Vector2(10.0, 4.0), 0.0)
	expect_vec3_near(Vector3(square[0].x, square[0].y, 0.0), Vector3(0.0, 3.0, 0.0), 0.0001, "first corner is bottom-left")
	expect_near(SpatialGeometry.polygon_area(square), 40.0, 0.0001, "a 10×4 rectangle is 40 cm²")
	var turned := SpatialGeometry.corners(Vector2.ZERO, Vector2(10.0, 4.0), deg_to_rad(90.0))
	expect_near(SpatialGeometry.polygon_area(turned), 40.0, 0.0001, "turning keeps the area")
	expect_near(SpatialGeometry.project(turned, Vector2.RIGHT).y, 2.0, 0.0001, "a quarter turn makes it 4 wide")


func test_inside_fraction() -> void:
	var inside := SpatialGeometry.corners(Vector2(50.0, 25.0), Vector2(10.0, 10.0), 0.0)
	expect_near(SpatialGeometry.inside_fraction(inside, CONTAINER), 1.0, 0.0001, "fully inside")
	var edge := SpatialGeometry.corners(Vector2(99.0, 25.0), Vector2(10.0, 10.0), 0.0)
	expect_near(SpatialGeometry.inside_fraction(edge, CONTAINER), 0.6, 0.0001, "4 of 10 cm out: 60% inside")
	var top := SpatialGeometry.corners(Vector2(50.0, 45.5), Vector2(10.0, 10.0), 0.0)
	expect_near(SpatialGeometry.inside_fraction(top, CONTAINER), 0.95, 0.0001, "the top edge counts like the others")
	var outside := SpatialGeometry.corners(Vector2(200.0, 25.0), Vector2(10.0, 10.0), 0.0)
	expect_near(SpatialGeometry.inside_fraction(outside, CONTAINER), 0.0, 0.0001, "far outside")
	var corner := SpatialGeometry.corners(Vector2(0.0, 0.0), Vector2(10.0, 10.0), deg_to_rad(45.0))
	expect_near(SpatialGeometry.inside_fraction(corner, CONTAINER), 0.25, 0.0001, "a diamond on the corner is a quarter inside")


func test_overlap() -> void:
	var a := SpatialGeometry.corners(Vector2(5.0, 5.0), Vector2(10.0, 10.0), 0.0)
	var touching := SpatialGeometry.corners(Vector2(15.0, 5.0), Vector2(10.0, 10.0), 0.0)
	var nearly := SpatialGeometry.corners(Vector2(14.95, 5.0), Vector2(10.0, 10.0), 0.0)
	var into := SpatialGeometry.corners(Vector2(14.0, 5.0), Vector2(10.0, 10.0), 0.0)
	var apart := SpatialGeometry.corners(Vector2(30.0, 5.0), Vector2(10.0, 10.0), 0.0)
	expect(not SpatialGeometry.overlaps(a, touching), "edge to edge is touching")
	expect(not SpatialGeometry.overlaps(a, nearly), "0.5 mm in is still touching")
	expect(SpatialGeometry.overlaps(a, into), "1 cm in overlaps")
	expect_near(SpatialGeometry.penetration_depth(a, into), 1.0, 0.0001, "by 1 cm")
	expect(not SpatialGeometry.overlaps(a, apart), "apart")
	# A diamond whose corner points into the gap next to a square: their boxes overlap, they don't.
	var diamond := SpatialGeometry.corners(Vector2(17.5, 17.5), Vector2(10.0, 10.0), deg_to_rad(45.0))
	expect(not SpatialGeometry.overlaps(a, diamond), "rotated shapes use their real outline, not a bounding box")
	var tilted := SpatialGeometry.corners(Vector2(12.0, 5.0), Vector2(10.0, 4.0), deg_to_rad(30.0))
	expect(SpatialGeometry.overlaps(a, tilted), "a tilted item reaching in overlaps")


## Stacks dropped in the window's own physics must come out as valid layouts.
func test_stacking_settles_valid() -> void:
	for stack: Array in [["ammo_556", "ammo_545", "ammo_9mm"], ["rifle_ak74m", "ammo_556", "ammo_545"], ["rifle_ak74m", "rifle_ar15", "smg_mp5sd"]]:
		var container := make_container()
		var hotbar := ItemContainer.new()
		root.add_child(hotbar)
		var window := BackpackWindow.new()
		root.add_child(window)
		window.open(hotbar, container, null)
		window.wake_physics()
		var bottom := 0.0
		for index in range(stack.size()):
			var height := SpatialItem.size_of(stack[index]).y
			window.known_items[index + 1] = ItemStack.new(stack[index], 1, {}, index + 1)
			window.make_body(index + 1, window.cm_to_px(window.areas[0], Vector2(50.0, bottom + height * 0.5)), 0.0)
			bottom += height + 0.5
		for _frame in range(90):
			await physics_frame
		window.build_proposals()
		expect_eq(window.preview_problem, "", "a settled stack of %s is valid" % [stack])
		window.free()
		hotbar.free()
		container.free()


func test_validate_layout() -> void:
	var good: Array[SpatialItem] = [box(1, Vector2(5.0, 2.5)), box(2, Vector2(16.0, 2.5))]
	expect_eq(SpatialGeometry.validate(good, CONTAINER), "", "two boxes side by side are valid")
	var overlapping: Array[SpatialItem] = [box(1, Vector2(5.0, 2.5)), box(2, Vector2(10.0, 2.5))]
	expect(SpatialGeometry.validate(overlapping, CONTAINER).contains("overlaps"), "overlapping boxes are not")
	var sticking_out: Array[SpatialItem] = [box(1, Vector2(-1.0, 2.5))]
	expect(SpatialGeometry.validate(sticking_out, CONTAINER).contains("sticks out"), "60% inside is not enough")
	var slightly_out: Array[SpatialItem] = [box(1, Vector2(95.5, 2.5))]
	expect_eq(SpatialGeometry.validate(slightly_out, CONTAINER), "", "up to 10% may stick out")
	var twice: Array[SpatialItem] = [box(1, Vector2(5.0, 2.5)), box(1, Vector2(30.0, 2.5))]
	expect(SpatialGeometry.validate(twice, CONTAINER).contains("twice"), "an item can't be in a layout twice")
	# Items sticking out are checked against each other with their whole outline.
	var edge_pair: Array[SpatialItem] = [box(1, Vector2(95.5, 2.5)), box(2, Vector2(95.5, 5.0))]
	expect(SpatialGeometry.validate(edge_pair, CONTAINER).contains("overlaps"), "items sticking out still can't overlap")
	var rifle := box(3, Vector2(50.0, 30.0), 30.0, "rifle_ar15")
	var with_rifle: Array[SpatialItem] = [box(1, Vector2(5.0, 2.5)), rifle]
	expect_eq(SpatialGeometry.validate(with_rifle, CONTAINER), "", "a tilted rifle fits")


func test_quantizing() -> void:
	var item := SpatialItem.new(1, "ammo_556", 1)
	item.set_transform_cm(Vector2(12.345, 6.789), deg_to_rad(-30.04))
	expect_eq(item.position_mm, Vector2i(123, 68), "positions are whole millimetres")
	expect_eq(item.rotation_ddeg, 3300, "rotations are tenths of a degree in 0..360")
	expect_near(item.get_angle(), deg_to_rad(330.0), 0.0001, "and read back as radians")
	expect_eq(SpatialItem.normalize_rotation(3600 + 15), 15, "a full turn wraps around")
	var copy := SpatialItem.from_dictionary(item.to_dictionary())
	expect(copy.same_placement(item) and copy.instance_id == 1 and copy.item_id == "ammo_556", "an item survives being sent as a Dictionary")
	expect_eq(SpatialItem.size_of("rifle_ar15"), Vector2(58.0, 14.0), "sizes come from the item definition")
	expect_eq(SpatialItem.size_of("unknown_thing"), SpatialItem.DEFAULT_SIZE_CM, "unknown items get the placeholder size")


func make_container() -> SpatialContainer:
	var container := SpatialContainer.new()
	root.add_child(container)
	return container


func test_container_items() -> void:
	var container := make_container()
	expect_eq(container.size_cm, CONTAINER, "the backpack is 100 × 50 cm")
	expect(container.add_item(box(1, Vector2(5.0, 2.5))), "an item goes in")
	expect(not container.add_item(box(2, Vector2(8.0, 2.5))), "an overlapping item is refused")
	expect(not container.add_item(box(1, Vector2(40.0, 2.5))), "the same instance can't go in twice")
	expect(container.add_item(box(2, Vector2(16.0, 2.5))), "a second box beside it goes in")
	expect_eq(container.count_item("ammo_556"), 60, "count_item adds up every item")
	var revision := container.revision
	expect_eq(container.take_item("ammo_556", 40), 40, "take_item takes what's asked for")
	expect(container.get_item(2) == null, "the last-added box is used first and leaves when empty")
	expect_eq(container.get_item(1).count, 20, "then the first one")
	expect(container.revision > revision, "every change bumps the revision")
	expect_eq(container.take_item("ammo_556", 50), 20, "take_item gives what there is")
	expect(container.items.is_empty(), "nothing left")
	container.free()


func test_apply_layout() -> void:
	var container := make_container()
	container.add_item(box(1, Vector2(5.0, 2.5)))
	container.add_item(box(2, Vector2(16.0, 2.5)))
	var layout := container.get_layout_copy()
	layout[0].set_transform_cm(Vector2(50.0, 2.5), 0.0)
	layout[0].count = 999
	expect(container.get_item(1).position_mm == Vector2i(50, 25), "a layout copy doesn't touch the container")
	expect_eq(container.apply_layout(layout), "", "a valid layout is applied")
	expect_eq(container.get_item(1).position_mm, Vector2i(500, 25), "the item moved")
	expect_eq(container.get_item(1).count, 30, "counts come from the container, not the layout")

	var bad := container.get_layout_copy()
	bad[1].set_transform_cm(Vector2(52.0, 2.5), 0.0)
	var revision := container.revision
	expect(not container.apply_layout(bad).is_empty(), "an overlapping layout is refused")
	expect_eq(container.get_item(2).position_mm, Vector2i(160, 25), "and nothing moved")
	expect_eq(container.revision, revision, "or changed revision")

	var missing := container.get_layout_copy()
	missing.remove_at(0)
	expect(not container.apply_layout(missing).is_empty(), "a layout that leaves an item out is refused")
	var extra := container.get_layout_copy()
	extra[1].instance_id = 99
	expect(not container.apply_layout(extra).is_empty(), "a layout with an unknown item is refused")
	container.free()


func test_sync_data() -> void:
	var container := make_container()
	container.add_item(box(1, Vector2(5.0, 2.5)))
	expect(container.dirty, "the server tracks that it changed")
	container.flush_sync()
	expect(not container.dirty, "flush_sync clears it")
	var data := container.to_array()
	use_client_peer()
	var client_copy := make_container()
	client_copy.sync_layout(7, data)
	expect_eq(client_copy.revision, 7, "the client takes the server's revision")
	expect(client_copy.get_item(1) != null and client_copy.get_item(1).same_placement(container.get_item(1)), "and its layout")
	client_copy.add_item(box(2, Vector2(30.0, 2.5)))
	expect(not client_copy.dirty, "a client never sends its backpack")
	use_server_peer()
	client_copy.free()
	container.free()


func test_player_backpack() -> void:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).new().create(self, false)
	fixture.players.spawn_player(1)
	var player: CharacterBody3D = fixture.players.get_player(1)
	await physics_frame
	var backpack: SpatialContainer = player.get_node("Backpack")
	var inventory: ItemContainer = player.get_node("Inventory")
	expect_eq(inventory.slot_count, 5, "five equipment slots")
	expect_eq(inventory.hotbar_size, 3, "the first three, the guns, are the hotbar")
	expect_eq(backpack.items.size(), 5, "players spawn with three ammo boxes and two kinds of grenade in the backpack")
	expect_eq(backpack.validate_layout(backpack.items), "", "in a valid layout")
	expect_eq(backpack.count_item("ammo_556"), 60, "60 rounds of 5.56")
	expect_eq(backpack.count_item("ammo_545"), 60, "60 of 5.45")
	expect_eq(backpack.count_item("ammo_9mm"), 60, "and 60 of 9mm")
	for item in backpack.items:
		expect(item.instance_id > 0, "each box has an instance id")
		expect_eq(item.position_mm.y, roundi(SpatialItem.size_of(item.item_id).y * 5.0), "lying on the bottom")
	var equipment: EquipmentController = player.get_node("Equipment")
	backpack.take_item("ammo_545", 10)
	equipment.reset_loadout()
	expect_eq(backpack.count_item("ammo_545"), 60, "a respawn refills the box")
	expect_eq(backpack.items.size(), 5, "without adding another")
	fixture.dispose()


func test_item_pictures() -> void:
	for item in ItemRegistry.get_all():
		expect(item.icon != null, "%s has a picture" % item.id)
	expect_eq(BackpackWindow.get_icon_size(Vector2(200.0, 100.0), Vector2(100.0, 50.0)), Vector2(100.0, 50.0), "a picture of the right shape fills its space")
	expect_eq(BackpackWindow.get_icon_size(Vector2(100.0, 100.0), Vector2(200.0, 40.0)), Vector2(50.0, 40.0), "others are stretched only a little")
	var small := Vector2(30.0, 30.0)
	expect_eq(BackpackWindow.get_tag_text(ItemStack.new("gauze", 3), small), "×3", "small items only show their count")
	expect_eq(BackpackWindow.get_tag_text(ItemStack.new("ammo_9mm", 30), small), "9mm ×30", "ammo always shows the round")


func test_backpack_window() -> void:
	var container := make_container()
	container.add_item(box(1, Vector2(5.0, 2.5)))
	expect(container.add_item(box(2, Vector2(54.0, 30.0), 10.0, "rifle_ar15")), "a tilted rifle goes in")
	var hotbar := ItemContainer.new()
	root.add_child(hotbar)
	hotbar.set_slot(1, "rifle_ak74m", 1, {}, 77)
	var window := BackpackWindow.new()
	root.add_child(window)
	window.open(hotbar, container, null)
	await physics_frame
	expect(window.is_open(), "the window opens")
	expect_eq(window.bodies.size(), 2, "one body per item")
	expect_eq(window.preview_hotbar, [0, 77, 0, 0, 0] as Array[int], "the slots show what's equipped")
	expect_eq(window.slot_panels.size(), 5, "main guns, pistol, armor and helmet")
	expect_eq(window.slot_labels[1].text, "AK-74M", "the AK is in the second main slot")
	expect(window.slot_icons[1].texture != null and window.slot_icons[0].texture == null, "only filled slots show a picture")
	window.slot_drag = 1
	expect(window.can_place_dragged(0), "it can go in the other main slot")
	for wrong_slot in [1, 2, 3, 4]:
		expect(not window.can_place_dragged(wrong_slot), "but not in slot %d" % wrong_slot)
	window.end_slot_drag()
	var area: Dictionary = window.areas[0]
	var point := Vector2(12.3, 45.6)
	var round_trip := window.px_to_cm(area, window.cm_to_px(area, point))
	expect_vec3_near(Vector3(round_trip.x, round_trip.y, 0.0), Vector3(point.x, point.y, 0.0), 0.0001, "cm and preview pixels convert both ways")
	expect(window.cm_to_px(area, Vector2.ZERO).y > window.cm_to_px(area, Vector2(0.0, 50.0)).y, "the container's bottom is drawn at the bottom")
	expect(not window.has_edits(), "opening changes nothing")

	var proposals := window.build_proposals()
	expect_eq(window.preview_problem, "", "the untouched preview is valid")
	expect_eq(proposals.size(), 2, "a request covers the backpack and the hotbar")
	var backpack_proposal: Dictionary = proposals[0]
	expect_eq(backpack_proposal.container, "backpack", "backpack first")
	expect_eq(int(backpack_proposal.revision), container.revision, "with the revision it was made against")
	var placed: Dictionary = {}
	for placement: Dictionary in backpack_proposal.items:
		placed[int(placement.instance_id)] = Vector2i(int(placement.x), int(placement.y))
	expect_eq(placed.get(1), container.get_item(1).position_mm, "untouched items are proposed where they are")
	expect_eq(Array(proposals[1].slots), [0, 77, 0, 0, 0], "and the hotbar as it is")

	# Nudge an item in the preview: that's an unconfirmed edit, and the container doesn't move.
	(window.bodies[1] as RigidBody2D).position.x += 10.0 * BackpackWindow.PX_PER_CM
	expect(window.has_edits(), "a moved body is an unconfirmed edit")
	window.read_preview()
	expect_eq(window.status, BackpackWindow.Status.EDITED, "shown as unconfirmed (red)")
	expect_eq(container.get_item(1).position_mm, Vector2i(50, 25), "the confirmed layout stays put")
	window.preview_hotbar[0] = 77
	window.preview_hotbar[1] = 0
	expect(window.has_edits(), "a hotbar change is an edit too")
	window.rebuild_from_confirmed()
	expect(not window.has_edits(), "Reset goes back to the confirmed state")
	window._on_move_result(5, true, "")
	expect_eq(window.status, BackpackWindow.Status.EDITED, "an answer to someone else's request is ignored")
	window.pending_request = 6
	window._on_move_result(6, false, "out of date")
	expect_eq(window.status, BackpackWindow.Status.REJECTED, "a refusal shows red")
	expect(window.problem_label.text.contains("out of date"), "with the reason")
	window.pending_request = 7
	window._on_move_result(7, true, "")
	expect_eq(window.status, BackpackWindow.Status.ACCEPTED, "an accepted move shows green")
	window.close()
	expect(not window.is_open() and window.bodies.is_empty(), "closing throws the preview away")
	window.free()
	hotbar.free()
	container.free()
