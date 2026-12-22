extends "res://tests/test_case.gd"
## Server-checked inventory moves: within and between the equipment slots, backpack and a crate; drops;
## who may edit a crate; and requests that must change nothing.

var fixture: RefCounted
var service: InventoryService
var player: CharacterBody3D
var hotbar: ItemContainer
var backpack: SpatialContainer
var next_request: int = 1000


func run_tests() -> Variant:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).new().create(self, false)
	service = fixture.inventory_service
	fixture.players.spawn_player(1)
	player = fixture.players.get_player(1)
	hotbar = player.get_node("Inventory")
	backpack = player.get_node("Backpack")
	await physics_frame
	# These tests move things around two ammo boxes and a pistol: start from that.
	hotbar.set_slot(2, "pistol_glock17", 1, {}, ItemInstanceIds.allocate())
	backpack.take_item("ammo_9mm", backpack.count_item("ammo_9mm"))

	test_instance_ids()
	test_move_within_backpack()
	test_refused_moves_change_nothing()
	test_retried_request()
	test_hotbar_and_backpack()
	await test_crate()
	test_drop()
	test_dead_player()
	fixture.dispose()
	return true


func request_id() -> int:
	next_request += 1
	return next_request


func placements(items: Array[SpatialItem]) -> Array:
	var result: Array = []
	for item in items:
		result.append({"instance_id": item.instance_id, "x": item.position_mm.x, "y": item.position_mm.y, "rot": item.rotation_ddeg})
	return result


func backpack_proposal(items: Array[SpatialItem], revision: int = -1) -> Dictionary:
	return {"container": "backpack", "revision": backpack.revision if revision < 0 else revision, "items": placements(items)}


func hotbar_slots() -> Array:
	var slots: Array = []
	for index in range(hotbar.slots.size()):
		slots.append(hotbar.get_slot_instance_id(index) if not hotbar.get_slot_item(index).is_empty() else 0)
	return slots


func move(proposals: Array) -> Dictionary:
	return service.handle_move(1, request_id(), proposals)


func test_instance_ids() -> void:
	var seen: Dictionary[int, bool] = {}
	for index in range(hotbar.hotbar_size):
		if hotbar.get_slot_item(index).is_empty():
			continue
		var instance_id := hotbar.get_slot_instance_id(index)
		expect(instance_id > 0, "the server gives starting hotbar items an instance id")
		expect(not seen.has(instance_id), "each its own")
		seen[instance_id] = true
	for item in backpack.items:
		expect(not seen.has(item.instance_id), "backpack items have their own ids too")


func test_move_within_backpack() -> void:
	var layout := backpack.get_layout_copy()
	layout[0].set_transform_cm(Vector2(50.0, 2.5), 0.0)
	var revision := backpack.revision
	var result := move([backpack_proposal(layout)])
	expect(bool(result.accepted), "a valid layout is accepted: %s" % result.reason)
	expect_eq(backpack.get_item(layout[0].instance_id).position_mm, Vector2i(500, 25), "the item moved")
	expect(backpack.revision > revision, "and the revision went up")


func test_refused_moves_change_nothing() -> void:
	var before := backpack.get_layout_copy()
	var revision := backpack.revision
	var moved := backpack.get_layout_copy()
	moved[0].set_transform_cm(Vector2(80.0, 2.5), 0.0)

	var stale := move([backpack_proposal(moved, revision - 1)])
	expect(not bool(stale.accepted) and str(stale.reason).contains("out of date"), "a stale revision is refused")

	var overlapping := backpack.get_layout_copy()
	overlapping[0].position_mm = overlapping[1].position_mm
	expect(not bool(move([backpack_proposal(overlapping)]).accepted), "an overlapping layout is refused")

	var missing := backpack.get_layout_copy()
	missing.remove_at(0)
	expect(not bool(move([backpack_proposal(missing)]).accepted), "a layout that loses an item is refused")

	var copied := backpack.get_layout_copy()
	var slots := hotbar_slots()
	slots[3] = copied[0].instance_id
	expect(not bool(move([backpack_proposal(copied), {"container": "hotbar", "slots": slots}]).accepted), "an item in two places is refused")

	var unknown := backpack.get_layout_copy()
	unknown[0].instance_id = 987654
	expect(not bool(move([backpack_proposal(unknown)]).accepted), "an unknown item is refused")

	var stolen := backpack.get_layout_copy()
	var ghost := SpatialItem.new(hotbar.get_slot_instance_id(0), "rifle_ar15", 1)
	ghost.set_transform_cm(Vector2(55.0, 30.0), 0.0)
	stolen.append(ghost)
	expect(not bool(move([backpack_proposal(stolen)]).accepted), "taking a hotbar item without touching the hotbar is refused")

	expect(not bool(move([backpack_proposal(moved), backpack_proposal(moved)]).accepted), "a container twice is refused")
	expect(not bool(move([]).accepted), "an empty request is refused")
	expect(not bool(move(["junk"]).accepted), "junk is refused")

	expect_eq(backpack.revision, revision, "after all that the revision is unchanged")
	for item in before:
		expect(backpack.get_item(item.instance_id).same_placement(item), "and every item is where it was")


func test_retried_request() -> void:
	var layout := backpack.get_layout_copy()
	layout[0].set_transform_cm(Vector2(30.0, 2.5), 0.0)
	var id := request_id()
	var first := service.handle_move(1, id, [backpack_proposal(layout)])
	expect(bool(first.accepted), "the first try is applied")
	var revision := backpack.revision
	var retry := service.handle_move(1, id, [backpack_proposal(layout, revision - 1)])
	expect(bool(retry.accepted), "a retry gets the same answer")
	expect_eq(backpack.revision, revision, "and isn't applied twice")


func test_hotbar_and_backpack() -> void:
	var rifle_id := hotbar.get_slot_instance_id(0)
	hotbar.set_slot_state(0, {"chamber": "ammo_556", "magazine": ["ammo_556", "ammo_556"]})
	var layout := backpack.get_layout_copy()
	var rifle := SpatialItem.new(rifle_id, "rifle_ar15", 1)
	rifle.set_transform_cm(Vector2(55.0, 30.0), deg_to_rad(5.0))
	layout.append(rifle)
	var slots := hotbar_slots()
	slots[0] = 0
	var result := move([backpack_proposal(layout), {"container": "hotbar", "slots": slots}])
	expect(bool(result.accepted), "hotbar -> backpack is accepted: %s" % result.reason)
	expect_eq(hotbar.get_slot_item(0), "", "the slot is empty")
	var stored := backpack.get_item(rifle_id)
	expect(stored != null and stored.item_id == "rifle_ar15", "the rifle is in the backpack")
	if stored != null:
		expect_eq(Array(stored.state.get("magazine", [])).size(), 2, "with its rounds")
	expect((player.get_node("Equipment") as EquipmentController).get_current() == null, "and no longer in hand")

	var back := backpack.get_layout_copy()
	for index in range(back.size()):
		if back[index].instance_id == rifle_id:
			back.remove_at(index)
			break
	slots = hotbar_slots()
	slots[0] = rifle_id
	result = move([backpack_proposal(back), {"container": "hotbar", "slots": slots}])
	expect(bool(result.accepted), "backpack -> hotbar is accepted: %s" % result.reason)
	expect_eq(hotbar.get_slot_item(0), "rifle_ar15", "the rifle is in slot 1")
	expect_eq(hotbar.get_slot_instance_id(0), rifle_id, "the same rifle")
	expect_eq(Array(hotbar.get_slot_state(0).get("magazine", [])).size(), 2, "still loaded the same")
	expect(backpack.get_item(rifle_id) == null, "and gone from the backpack")

	slots = hotbar_slots()
	var swapped: Variant = slots[0]
	slots[0] = slots[1]
	slots[1] = swapped
	expect(bool(move([{"container": "hotbar", "slots": slots}]).accepted), "swapping the main guns is accepted")
	expect_eq(hotbar.get_slot_item(1), "rifle_ar15", "the rifle moved to slot 2")
	expect_eq(hotbar.get_slot_item(0), "rifle_ak74m", "and the AK to slot 1")

	# Items only go in slots they fit.
	for wrong_slot in [2, 3, 4]:
		slots = hotbar_slots()
		swapped = slots[1]
		slots[1] = slots[wrong_slot]
		slots[wrong_slot] = swapped
		result = move([{"container": "hotbar", "slots": slots}])
		expect(not bool(result.accepted) and str(result.reason).contains("slot"), "a rifle is refused in slot %d" % (wrong_slot + 1))
	expect_eq(hotbar.get_slot_item(1), "rifle_ar15", "and stays where it was")
	layout = backpack.get_layout_copy()
	slots = hotbar_slots()
	slots[4] = layout[0].instance_id
	layout.remove_at(0)
	expect(not bool(move([backpack_proposal(layout), {"container": "hotbar", "slots": slots}]).accepted), "ammo is refused in the helmet slot")
	expect_eq(hotbar.get_slot_item(4), "", "which stays empty")


func test_crate() -> void:
	var crate: LootCrate = fixture.add_crate("Crate", player.global_position + Vector3(1.5, 0.0, 0.0))
	await process_frame
	var crate_item := SpatialItem.new(ItemInstanceIds.allocate(), "ammo_556", 30)
	crate_item.set_transform_cm(Vector2(5.0, 2.5), 0.0)
	crate.storage.add_item(crate_item)
	var crate_proposal := func(items: Array[SpatialItem]) -> Dictionary:
		return {"container": "crate", "crate_id": "Crate", "revision": crate.storage.revision, "items": placements(items)}

	expect(not bool(move([crate_proposal.call(crate.storage.get_layout_copy())]).accepted), "a crate you haven't opened can't be edited")
	expect(service.handle_open_crate(1, "Crate"), "a player next to a crate can open it")
	expect(service.holds_lease(1, "Crate"), "and holds it")
	expect_eq(crate.storage.viewer_peer_id, 1, "its contents go to them")

	fixture.players.spawn_player(2)
	var other: CharacterBody3D = fixture.players.get_player(2)
	other.global_position = crate.global_position + Vector3(-1.0, 0.0, 0.0)
	expect(not service.handle_open_crate(2, "Crate"), "a second player can't open it at the same time")

	# Crate -> backpack, in one request.
	var layout := backpack.get_layout_copy()
	var taken := crate_item.copy()
	taken.set_transform_cm(Vector2(80.0, 2.5), 0.0)
	layout.append(taken)
	var empty_crate: Array[SpatialItem] = []
	var result := move([backpack_proposal(layout), crate_proposal.call(empty_crate)])
	expect(bool(result.accepted), "crate -> backpack is accepted: %s" % result.reason)
	expect(crate.storage.items.is_empty(), "the crate is empty")
	expect_eq(backpack.get_item(crate_item.instance_id).count, 30, "the box is in the backpack, count and all")

	service.handle_close_crate(1, "Crate")
	expect(not service.holds_lease(1, "Crate"), "closing lets go of it")
	expect_eq(crate.storage.viewer_peer_id, 0, "and nobody sees it any more")
	expect(service.handle_open_crate(2, "Crate"), "now the other player can open it")

	# The lease ends on its own when the editor walks away, goes quiet, or dies.
	other.global_position = crate.global_position + Vector3(10.0, 0.0, 0.0)
	service.check_leases()
	expect(not service.holds_lease(2, "Crate"), "walking away ends the lease")
	expect(service.handle_open_crate(1, "Crate"), "reopened")
	service.leases["Crate"].active_msec = Time.get_ticks_msec() - int(InventoryService.LEASE_IDLE_SECONDS * 1000.0) - 1
	service.check_leases()
	expect(not service.holds_lease(1, "Crate"), "a minute without a request ends the lease")
	other.global_position = crate.global_position
	expect(not service.handle_open_crate(2, "Missing"), "a crate that doesn't exist can't be opened")
	expect(service.handle_open_crate(2, "Crate"), "reopened by the other player")
	(other.get_node("State") as PlayerState).status = PlayerState.LifeStatus.INCAPACITATED
	service.check_leases()
	expect(not service.holds_lease(2, "Crate"), "dying ends the lease")
	(other.get_node("State") as PlayerState).status = PlayerState.LifeStatus.ALIVE


func test_drop() -> void:
	var box := backpack.items[0]
	var instance_id := box.instance_id
	var loot_before: int = fixture.loot_service.loot.size()
	var result := service.handle_drop(1, request_id(), instance_id)
	expect(bool(result.accepted), "dropping from the backpack is accepted")
	expect(backpack.get_item(instance_id) == null, "the item left the backpack")
	expect_eq(fixture.loot_service.loot.size(), loot_before + 1, "and lies on the ground")
	var dropped := false
	for record: Dictionary in fixture.loot_service.loot.values():
		if int(record.instance_id) == instance_id:
			dropped = int(record.amount) == box.count
	expect(dropped, "as the same item with the same count")
	expect(not bool(service.handle_drop(1, request_id(), instance_id).accepted), "it can't be dropped twice")
	var slot_item := hotbar.get_slot_instance_id(2)
	expect(bool(service.handle_drop(1, request_id(), slot_item).accepted), "a hotbar item can be dropped")
	expect_eq(hotbar.get_slot_item(2), "", "its slot is empty")


func test_dead_player() -> void:
	(player.get_node("State") as PlayerState).status = PlayerState.LifeStatus.INCAPACITATED
	expect(not bool(move([backpack_proposal(backpack.get_layout_copy())]).accepted), "a dead player can't move items")
	expect(not service.handle_open_crate(1, "Crate"), "or open crates")
	(player.get_node("State") as PlayerState).status = PlayerState.LifeStatus.ALIVE
