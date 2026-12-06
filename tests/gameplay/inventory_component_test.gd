extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	use_server_peer()
	var inventory_script: GDScript = load("res://scripts/inventory/inventory_component.gd")
	var inventory: Node = inventory_script.new()
	root.add_child(inventory)

	var emissions: Array[Dictionary] = []
	inventory.inventory_changed.connect(func(snapshot: Dictionary) -> void:
		emissions.append(snapshot)
	)

	inventory.maximum_slots = 1
	expect(inventory.add_item("ammo", 2), "add_item should accept initial valid item")
	expect(inventory.add_item("ammo", 3), "add_item should stack existing item even at slot limit")
	expect(not inventory.add_item("medkit", 1), "add_item should reject new item when slots are full")
	expect(not inventory.add_item("", 1), "add_item should reject empty item_id")
	expect(not inventory.add_item("ammo", 0), "add_item should reject non-positive amount")
	expect(not inventory.add_item("ammo", -2), "add_item should reject negative amount")

	expect(inventory.has_item("ammo"), "has_item default amount 1 should succeed")
	expect(inventory.has_item("ammo", 5), "has_item should match stacked quantity")
	expect(not inventory.has_item("ammo", 6), "has_item should fail above owned quantity")
	expect(not inventory.has_item("ammo", 0), "has_item should reject non-positive amount")

	var snapshot: Dictionary = inventory.get_items_snapshot()
	expect_eq(snapshot.get("ammo", 0), 5, "snapshot should report 5 ammo")
	snapshot["ammo"] = 999
	expect_eq(inventory.get_items_snapshot().get("ammo", 0), 5, "mutating snapshot should not mutate internal inventory")

	expect(not inventory.remove_item("ammo", 6), "remove_item should reject removing more than owned")
	expect(not inventory.remove_item("ammo", 0), "remove_item should reject non-positive amount")
	expect(not inventory.remove_item("missing", 1), "remove_item should reject absent item")
	expect(inventory.remove_item("ammo", 2), "partial remove_item should succeed")
	expect_eq(inventory.get_items_snapshot().get("ammo", 0), 3, "remaining ammo after partial removal should be 3")
	expect(inventory.remove_item("ammo", 3), "exact remove_item should empty slot")
	expect(not inventory.has_item("ammo"), "has_item should be false after removing all ammo")
	expect(inventory.add_item("medkit", 1), "freed slot should accept a different item")

	# Non-server client guard
	use_client_peer()
	expect(not inventory.add_item("bandage", 1), "non-server should not mutate inventory via add_item")
	expect(not inventory.remove_item("medkit", 1), "non-server should not mutate inventory via remove_item")
	use_server_peer()

	expect_eq(emissions.size(), 5, "inventory_changed should emit only for valid mutations")
	inventory.free()
	return true
