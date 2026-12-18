extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")
	var fixture: RefCounted = world_fixture_script.create(self, false)
	var loot_service: Node = fixture.loot_service

	# Invalid spawn_loot inputs
	expect_eq(loot_service.spawn_loot("", 1, Vector3.ZERO), -1, "empty item_id rejected")
	expect_eq(loot_service.spawn_loot("medkit", 0, Vector3.ZERO), -1, "zero amount rejected")
	expect_eq(loot_service.spawn_loot("medkit", -2, Vector3.ZERO), -1, "negative amount rejected")

	var lid1: int = loot_service.spawn_loot("medkit", 2, Vector3(0.0, 0.0, 0.0))
	var lid2: int = loot_service.spawn_loot("ammo", 10, Vector3(1.0, 0.0, 0.0))
	expect_eq(lid1, 1, "first loot id should be 1")
	expect_eq(lid2, 2, "second loot id should be 2")

	# Missing loot / missing player
	expect(not loot_service.try_pickup(1, 999), "missing loot_id fails")
	expect(not loot_service.try_pickup(999, lid1), "missing player fails")

	fixture.players.spawn_player(1)
	var player: CharacterBody3D = fixture.players.get_player(1)

	# Out of range (> 2.5m)
	player.position = Vector3(5.0, 0.0, 0.0)
	expect(not loot_service.try_pickup(1, lid1), "pickup beyond PICKUP_DISTANCE fails")

	# Non-ALIVE player cannot pick up
	player.position = Vector3(0.5, 0.0, 0.0)
	player.state.status = player_state_script.LifeStatus.INCAPACITATED
	expect(not loot_service.try_pickup(1, lid1), "incapacitated player cannot pick up loot")
	player.state.status = player_state_script.LifeStatus.ALIVE

	# Full inventory preserves loot in world
	var inventory: ItemContainer = player.get_node("Inventory")
	var free_slots: Array[int] = []
	for slot in range(inventory.slot_count):
		if inventory.get_slot_item(slot).is_empty():
			free_slots.append(slot)
			inventory.set_slot(slot, "filler")
	expect(not loot_service.try_pickup(1, lid1), "full inventory rejects pickup")
	expect(loot_service.loot.has(lid1), "rejected pickup leaves loot in world")

	# Room for one of the two medkits (they don't stack): a partial pickup leaves the rest.
	inventory.clear_slot(free_slots[0])
	expect(loot_service.try_pickup(1, lid1), "a partial pickup succeeds")
	expect_eq(int(loot_service.loot[lid1].amount), 1, "what didn't fit stays on the ground")

	# Valid pickup transfers items and removes loot
	inventory.clear_slot(free_slots[1])
	expect(loot_service.try_pickup(1, lid1), "valid pickup succeeds")
	expect(inventory.has_item("medkit", 2), "inventory receives looted items")
	expect(not loot_service.loot.has(lid1), "loot erased after pickup")
	expect(not loot_service.try_pickup(1, lid1), "cannot pick up same loot twice")

	# Non-server guard
	use_client_peer()
	expect_eq(loot_service.spawn_loot("bandage", 1, Vector3.ZERO), -1, "non-server spawn_loot returns -1")
	loot_service.request_pickup(lid2)
	expect(loot_service.loot.has(lid2), "non-server request_pickup leaves loot untouched")
	use_server_peer()

	fixture.dispose()
	return true
