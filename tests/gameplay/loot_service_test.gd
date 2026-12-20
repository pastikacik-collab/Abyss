extends "res://tests/test_case.gd"
## Ground loot: records, the cubes every peer sees, and whole-item pickup into the hotbar.


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")
	var fixture: RefCounted = world_fixture_script.create(self, false)
	var loot_service: Node = fixture.loot_service
	await process_frame

	# Invalid spawn_loot inputs
	expect_eq(loot_service.spawn_loot("", 1, Vector3.ZERO), -1, "empty item_id rejected")
	expect_eq(loot_service.spawn_loot("medkit", 0, Vector3.ZERO), -1, "zero amount rejected")
	expect_eq(loot_service.spawn_loot("medkit", -2, Vector3.ZERO), -1, "negative amount rejected")

	var lid1: int = loot_service.spawn_loot("medkit", 2, Vector3(0.0, 0.0, 0.0), {"used": 1})
	var lid2: int = loot_service.spawn_loot("ammo", 10, Vector3(1.0, 0.0, 0.0))
	var lid3: int = loot_service.spawn_loot("rifle_ar15", 1, Vector3(0.5, 0.0, 0.0), {}, 4242)
	expect_eq(lid1, 1, "first loot id should be 1")
	expect_eq(lid2, 2, "second loot id should be 2")
	var instance1: int = int(loot_service.loot[lid1].instance_id)
	expect(instance1 > 0, "new loot gets an instance id")
	expect(int(loot_service.loot[lid2].instance_id) != instance1, "every item gets its own instance id")
	expect_eq(int(loot_service.loot[lid3].instance_id), 4242, "a given instance id is kept")

	# Every record has a cube under World/Loot that names the item.
	var node1: GroundLoot = loot_service.get_loot_node(lid1)
	expect(node1 != null, "spawned loot has a ground cube")
	if node1 != null:
		expect_eq(node1.item_id, "medkit", "the cube knows its item")
		expect_eq(node1.instance_id, instance1, "and its instance id")
		expect_eq(node1.collision_layer, GroundLoot.COLLISION_LAYER, "on the loot-only physics layer")
		expect(node1.get_node_or_null("Visual/cardboard_box_2") is MeshInstance3D, "drawn as the dropped box")
		expect(node1.get_node_or_null("Shape") is CollisionShape3D, "with the box's collision shape")
	var rifle_node: GroundLoot = loot_service.get_loot_node(lid3)
	expect(rifle_node != null and rifle_node.get_display_name() == "M4A4", "the cube shows the item's display name")

	# Missing loot / missing player
	expect(not loot_service.try_pickup(1, 999), "missing loot_id fails")
	expect(not loot_service.try_pickup(999, lid1), "missing player fails")

	fixture.players.spawn_player(1)
	var player: CharacterBody3D = fixture.players.get_player(1)
	# The starting loadout fills the hotbar; free a slot for the pickups below.
	(player.get_node("Inventory") as ItemContainer).clear_slot(4)

	# Out of range (> 2.5m)
	player.position = Vector3(5.0, 0.0, 0.0)
	expect(not loot_service.try_pickup(1, lid1), "pickup beyond PICKUP_DISTANCE fails")

	# Non-ALIVE player cannot pick up
	player.position = Vector3(0.5, 0.0, 0.0)
	player.state.status = player_state_script.LifeStatus.INCAPACITATED
	expect(not loot_service.try_pickup(1, lid1), "incapacitated player cannot pick up loot")
	player.state.status = player_state_script.LifeStatus.ALIVE

	# A full hotbar rejects the pickup even with room in the backpack; the loot stays and jumps.
	var inventory: ItemContainer = player.get_node("Inventory")
	var free_hotbar: Array[int] = []
	for slot in range(inventory.hotbar_size):
		if inventory.get_slot_item(slot).is_empty():
			free_hotbar.append(slot)
			inventory.set_slot(slot, "filler")
	var backpack: SpatialContainer = player.get_node("Backpack")
	var backpack_items_before := backpack.items.size()
	expect(not loot_service.handle_pickup_request(1, lid1), "full hotbar rejects pickup")
	expect(loot_service.loot.has(lid1), "rejected pickup leaves loot in world")
	expect_eq(int(loot_service.loot[lid1].amount), 2, "nothing was taken from it")
	expect_eq(backpack.items.size(), backpack_items_before, "and it didn't go into the backpack")
	expect(loot_service.get_loot_node(lid1) != null, "its cube is still there")
	if node1 != null:
		expect(node1.jump_tween != null and node1.jump_tween.is_valid(), "the cube jumps for the requester")

	# A whole item goes into the first empty hotbar slot, unmerged, with its state and identity.
	inventory.clear_slot(free_hotbar[0])
	expect(loot_service.handle_pickup_request(1, lid1), "valid pickup succeeds")
	expect_eq(inventory.get_slot_item(free_hotbar[0]), "medkit", "into the empty hotbar slot")
	expect_eq(inventory.get_slot_count(free_hotbar[0]), 2, "the whole item, count and all")
	expect_eq(inventory.get_slot_state(free_hotbar[0]), {"used": 1}, "with its state")
	expect_eq(inventory.get_slot_instance_id(free_hotbar[0]), instance1, "and its instance id")
	expect(not loot_service.loot.has(lid1), "loot erased after pickup")
	await process_frame
	expect(loot_service.get_loot_node(lid1) == null, "its cube is gone")
	expect(not loot_service.handle_pickup_request(1, lid1), "a duplicate request picks up nothing")
	expect_eq(inventory.count_item("medkit"), 2, "and duplicates nothing")

	# Dropping keeps the instance id; picking it up again keeps it too.
	var dropped_id: int = loot_service.drop_slot(1, free_hotbar[0])
	expect(dropped_id > 0, "the item is dropped")
	expect_eq(int(loot_service.loot[dropped_id].instance_id), instance1, "the dropped item keeps its instance id")
	expect_eq(int(loot_service.loot[dropped_id].amount), 2, "and its count")
	expect(loot_service.get_loot_node(dropped_id) != null, "and lies on the ground as a cube")
	expect(loot_service.try_pickup(1, dropped_id), "it can be picked up again")
	expect_eq(inventory.get_slot_instance_id(free_hotbar[0]), instance1, "still the same item")

	# Starting-loadout items get their instance id from the server, and keep it when dropped.
	var loadout_slot := inventory.slots.find("rifle_ar15")
	if loadout_slot >= 0:
		var rifle_id := inventory.get_slot_instance_id(loadout_slot)
		expect(rifle_id > 0, "starting items have an instance id")
		var rifle_loot: int = loot_service.drop_slot(1, loadout_slot)
		expect_eq(int(loot_service.loot[rifle_loot].instance_id), rifle_id, "and keep it when dropped")

	# Looking at a cube within reach: F would pick it up, and the prompt says what.
	var interaction: InteractionService = fixture.interaction_service
	var camera := player.get_node(InteractionService.CAMERA_PATH) as Camera3D
	var aimed_spot := camera.global_position - camera.global_basis.z * 1.2
	var aimed_id: int = loot_service.spawn_loot("rifle_ak74m", 1, aimed_spot - Vector3.UP * GroundLoot.HEIGHT * 0.5)
	await physics_frame
	await physics_frame
	var target: Dictionary = interaction.get_aimed_target(player)
	expect_eq(target.kind, "loot", "the aimed cube is the interaction target")
	expect_eq(int(target.loot_id), aimed_id, "with its loot id")
	expect_eq(target.action, "Pick up AK-74M", "the prompt names the action and item")
	player.global_position += camera.global_basis.z * 3.0
	await physics_frame
	expect_eq(interaction.get_aimed_target(player).action, "", "nothing to do out of reach")

	# Non-server guard
	use_client_peer()
	expect_eq(loot_service.spawn_loot("bandage", 1, Vector3.ZERO), -1, "non-server spawn_loot returns -1")
	loot_service.request_pickup(lid2)
	expect(loot_service.loot.has(lid2), "non-server request_pickup leaves loot untouched")
	use_server_peer()

	fixture.dispose()
	return true
