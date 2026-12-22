extends "res://tests/test_case.gd"
## Slot containers: the player's equipment slots, and the generic slot storage it's built on (here with
## extra slots past them, which only the owner hears about). Stacks, item state, and which
## changes are sent to whom.


func run_tests() -> Variant:
	use_server_peer()
	test_stacking()
	test_taking_and_removing()
	test_item_state()
	test_sync_bookkeeping()
	test_client_applies_server_slots()
	test_equipping()
	return true


func test_equipping() -> void:
	var inventory := make_container()
	for index in range(5):
		expect_eq(ItemContainer.accepts_item(index, "rifle_ar15"), index < 2, "a rifle fits the main slots only (slot %d)" % index)
		expect_eq(ItemContainer.accepts_item(index, "pistol_glock17"), index == 2, "a pistol fits the pistol slot only (slot %d)" % index)
		expect(not ItemContainer.accepts_item(index, "ammo_556"), "ammo fits none (slot %d)" % index)
		expect(not ItemContainer.accepts_item(index, "unknown_item"), "nor do unknown items (slot %d)" % index)
	expect(not ItemContainer.accepts_item(-1, "rifle_ar15") and not ItemContainer.accepts_item(5, "rifle_ar15"), "nothing fits outside the equipment slots")

	inventory.set_slot(0, "rifle_ar15")
	expect_eq(inventory.equip_in_free_slot(ItemStack.new("rifle_ak74m", 1, {"note": "x"}, 77)), 1, "a second rifle goes in the second main slot")
	expect_eq(inventory.get_slot_state(1), {"note": "x"}, "with its state")
	expect_eq(inventory.get_slot_instance_id(1), 77, "and its instance id")
	expect_eq(inventory.equip_in_free_slot(ItemStack.new("smg_mp5sd", 1)), -1, "a third main gun has no slot")
	expect_eq(inventory.equip_in_free_slot(ItemStack.new("pistol_glock17", 1)), 2, "a pistol still does")
	expect_eq(inventory.equip_in_free_slot(ItemStack.new("grenade_frag", 1)), -1, "grenades aren't equipped")
	expect_eq(inventory.equip_in_free_slot(null), -1, "no stack, no slot")
	expect_eq(inventory.take_stack(1).instance_id, 77, "taking it out keeps the instance id")
	expect_eq(inventory.get_slot_instance_id(1), 0, "an emptied slot has no instance id")
	inventory.set_slot(0, "rifle_ar15", 1, {}, 5)
	inventory.set_slot(0, "rifle_ar15", 1, {"rounds": 3})
	expect_eq(inventory.get_slot_instance_id(0), 5, "refilling the same item keeps its instance id")

	expect(inventory.select_slot(ItemContainer.QUICK_SLOT_BASE), "a quick slot can be selected")
	expect(not inventory.select_slot(3), "armor can't be")
	expect_eq(ItemContainer.get_quick_item(ItemContainer.QUICK_SLOT_BASE), "grenade_frag", "the first quick slot is the frag")
	expect_eq(ItemContainer.get_quick_item(0), "", "a gun slot is no quick slot")
	inventory.queue_free()


## 17 slots: the 5 equipment slots plus 12 owner-only ones, to test both kinds.
func make_container() -> ItemContainer:
	var container := ItemContainer.new()
	container.slot_count = 17
	root.add_child(container)
	return container


func test_stacking() -> void:
	var inventory := make_container()
	expect(inventory.is_hotbar_slot(2) and not inventory.is_hotbar_slot(3), "slots 0-2 are the hotbar")
	expect(ItemContainer.is_equipment_slot(4) and not ItemContainer.is_equipment_slot(5), "slots 0-4 are equipment")

	expect_eq(inventory.add_item("ammo_556", 100), 100, "ammo goes in")
	expect_eq(inventory.add_item("ammo_556", 50), 50, "more ammo goes in")
	expect_eq(inventory.get_slot_count(0), 120, "it tops up the first stack to max_stack (120)")
	expect_eq(inventory.get_slot_count(1), 30, "and starts a second stack with the rest")
	expect_eq(inventory.count_item("ammo_556"), 150, "count_item adds up every stack")
	expect_eq(inventory.add_item("rifle_ar15", 2), 2, "two rifles go in")
	expect(inventory.get_slot_count(2) == 1 and inventory.get_slot_count(3) == 1, "rifles don't stack: one per slot")
	expect_eq(inventory.add_item("", 5), 0, "an empty id adds nothing")
	expect_eq(inventory.add_item("ammo_556", 0), 0, "a zero count adds nothing")

	for slot in range(inventory.slot_count):
		if inventory.get_slot_item(slot).is_empty():
			inventory.set_slot(slot, "filler")
	expect_eq(inventory.add_item("ammo_556", 100), 90, "a full inventory still tops up existing stacks")
	expect_eq(inventory.add_item("grenade_frag", 1), 0, "but has no room for a new item")
	inventory.free()


func test_taking_and_removing() -> void:
	var inventory := make_container()
	inventory.set_slot(0, "ammo_556", 10)
	inventory.set_slot(6, "ammo_556", 20)
	expect_eq(inventory.take_item("ammo_556", 25), 25, "take_item takes what's asked for")
	expect_eq(inventory.get_slot_item(6), "", "from the last slots first, emptying it")
	expect_eq(inventory.get_slot_count(0), 5, "then from the hotbar")
	expect_eq(inventory.take_item("ammo_556", 50), 5, "take_item gives what there is")
	expect_eq(inventory.count_item("ammo_556"), 0, "nothing left")

	inventory.set_slot(7, "grenade_frag", 3)
	expect(inventory.has_item("grenade_frag", 3), "has_item matches the count")
	expect(not inventory.has_item("grenade_frag", 4), "and fails above it")
	expect(not inventory.has_item("grenade_frag", 0), "and rejects zero")
	expect(not inventory.remove_item("grenade_frag", 4), "remove_item is all or nothing")
	expect_eq(inventory.get_slot_count(7), 3, "a refused removal changes nothing")
	expect(inventory.remove_item("grenade_frag", 3), "removing exactly what's there works")
	expect(inventory.consume_from_slot(0) == false, "an empty slot has nothing to consume")
	inventory.free()


func test_item_state() -> void:
	var inventory := make_container()
	var loaded := {"chamber": "ammo_556", "magazine": ["ammo_556", "ammo_556"]}
	expect_eq(inventory.add_item("rifle_ar15", 1, loaded), 1, "a rifle with rounds goes in")
	expect_eq(inventory.get_slot_state(0), loaded, "its state is kept with it")
	(loaded["magazine"] as Array).clear()
	expect_eq(Array(inventory.get_slot_state(0).magazine).size(), 2, "the inventory keeps its own copy")

	inventory.add_item("ammo_556", 5, {"note": "marked"})
	inventory.add_item("ammo_556", 5)
	expect_eq(inventory.get_slot_count(1), 5, "a stack with state isn't merged into")
	expect_eq(inventory.get_slot_count(2), 5, "plain items get their own stack")

	var stack := inventory.take_stack(0)
	expect(stack != null and stack.item_id == "rifle_ar15" and stack.count == 1, "take_stack returns the stack")
	expect_eq(Array(stack.state.magazine).size(), 2, "with its state")
	expect_eq(inventory.get_slot_item(0), "", "and empties the slot")
	expect(inventory.take_stack(0) == null, "an empty slot gives no stack")
	expect_eq(inventory.add_stack(stack), 1, "the stack goes back in whole")
	expect_eq(Array(inventory.get_slot_state(0).magazine).size(), 2, "still loaded")
	var copy := ItemStack.from_dictionary(stack.to_dictionary())
	expect(copy.item_id == stack.item_id and copy.state == stack.state, "a stack survives being sent as a Dictionary")

	var replaced: Array[int] = []
	inventory.slot_state_replaced.connect(func(slot: int) -> void: replaced.append(slot))
	inventory.set_slot_state(0, {"chamber": ""})
	expect(replaced.is_empty(), "a gun saving its own state is not a replacement")
	inventory.replace_slot_state(0, {})
	expect_eq(replaced, [0] as Array[int], "the server replacing it is")
	inventory.free()


func test_sync_bookkeeping() -> void:
	var inventory := make_container()
	inventory.set_slot(0, "rifle_ar15")
	inventory.set_slot(8, "ammo_556", 30)
	expect(inventory.dirty_slots.has(0) and inventory.dirty_slots.has(8), "the server tracks what changed")
	inventory.clear_dirty()
	expect(inventory.dirty_slots.is_empty(), "a change every peer made itself isn't sent")
	inventory.set_slot_state(0, {"chamber": "ammo_556"})
	expect(inventory.dirty_slots.is_empty(), "a gun saving its rounds sends nothing")
	inventory.take_item("ammo_556", 10)
	expect(inventory.dirty_slots.has(8), "taking ammo marks its slot")
	inventory.flush_sync()
	expect(inventory.dirty_slots.is_empty(), "flush_sync sends and clears the changes")

	use_client_peer()
	inventory.set_slot(1, "grenade_frag", 2)
	expect(inventory.dirty_slots.is_empty(), "a client never sends its inventory")
	use_server_peer()
	inventory.free()


func test_client_applies_server_slots() -> void:
	var inventory := make_container()
	inventory.set_slot(0, "rifle_ar15", 1, {"chamber": "ammo_556", "magazine": []})
	var replaced: Array[int] = []
	inventory.slot_state_replaced.connect(func(slot: int) -> void: replaced.append(slot))
	use_client_peer()
	inventory.sync_slot(9, "ammo_556", 60, {})
	expect_eq(inventory.get_slot_count(9), 60, "the owner receives backpack slots")
	inventory.sync_slot(0, "rifle_ar15", 1, {"chamber": "ammo_556", "magazine": []})
	expect(replaced.is_empty(), "the same state again is not a replacement")
	inventory.sync_slot(0, "rifle_ar15", 1, {})
	expect_eq(replaced, [0] as Array[int], "a new state for the same item tells the held gun to reload it")
	inventory.sync_slot(9, "", 0, {})
	expect_eq(inventory.get_slot_item(9), "", "an empty sync clears the slot")
	use_server_peer()
	inventory.sync_slot(9, "ammo_556", 999, {})
	expect_eq(inventory.get_slot_item(9), "", "the server ignores slot syncs")
	inventory.free()
