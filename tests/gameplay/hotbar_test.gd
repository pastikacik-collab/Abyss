extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	test_hotbar_component()
	test_item_catalog()
	await test_hotbar_ui()
	await test_player_starts_with_rifle()
	return true


func test_hotbar_component() -> void:
	var hotbar := ItemContainer.new()
	expect_eq(hotbar.hotbar_size, 3, "the hotbar has 3 slots")
	expect_eq(hotbar.slots.size(), 5, "with armor and helmet that makes 5: the backpack is a separate container")
	expect_eq(hotbar.selected_slot, 0, "first slot should be selected by default")
	expect_eq(hotbar.get_selected_item(), "", "slots should start empty")

	var slot_emissions: Array[Array] = []
	var selection_emissions: Array[int] = []
	hotbar.slots_changed.connect(func(snapshot: Array[String]) -> void: slot_emissions.append(snapshot))
	hotbar.selected_slot_changed.connect(func(index: int) -> void: selection_emissions.append(index))

	expect(hotbar.set_slot(0, "rifle_ar15"), "set_slot should accept a valid slot")
	expect(not hotbar.set_slot(0, "rifle_ar15"), "set_slot should ignore setting the same item")
	expect(not hotbar.set_slot(-1, "rifle_ar15"), "set_slot should reject negative index")
	expect(not hotbar.set_slot(hotbar.slot_count, "rifle_ar15"), "set_slot should reject index past the end")
	expect(not hotbar.set_slot(1, ""), "set_slot should reject empty item id")
	expect_eq(hotbar.get_selected_item(), "rifle_ar15", "selected slot 0 should hold the rifle")

	expect_eq(hotbar.add_item("medkit"), 1, "add_item adds the item")
	expect_eq(hotbar.get_slot_item(1), "medkit", "into the first empty slot")
	expect_eq(hotbar.add_item(""), 0, "add_item should reject empty item id")
	for index in range(2, hotbar.slot_count):
		hotbar.add_item("filler_%d" % index)
	expect_eq(hotbar.add_item("overflow"), 0, "add_item should fail when every slot is full")

	expect(hotbar.select_slot(1), "select_slot should accept a valid slot")
	expect(not hotbar.select_slot(1), "select_slot should ignore reselecting the same slot")
	expect(not hotbar.select_slot(9), "select_slot should reject an invalid slot")
	expect(not hotbar.select_slot(3), "armor and helmet can't be selected")
	expect_eq(hotbar.get_selected_item(), "medkit", "selected item should follow selection")

	expect(hotbar.clear_slot(1), "clear_slot should empty a filled slot")
	expect(not hotbar.clear_slot(1), "clear_slot should ignore an already empty slot")
	expect_eq(hotbar.get_slot_item(1), "", "cleared slot should be empty")
	expect_eq(hotbar.get_slot_item(42), "", "out-of-range slot should read as empty")

	var snapshot := hotbar.get_slots_snapshot()
	snapshot[0] = "tampered"
	expect_eq(hotbar.get_slot_item(0), "rifle_ar15", "mutating a snapshot should not change the hotbar")

	expect_eq(slot_emissions.size(), hotbar.slot_count + 1, "slots_changed should emit only for real changes")
	expect_eq(selection_emissions, [1] as Array[int], "selected_slot_changed should emit once")

	hotbar.slot_count = 2
	hotbar.resize_slots()
	expect_eq(hotbar.slots.size(), 3, "the inventory never shrinks below the hotbar")
	hotbar.free()


func test_item_catalog() -> void:
	expect_eq(ItemRegistry.get_display_name("rifle_ar15"), "M4A4", "rifle should display as M4A4")
	expect_eq(ItemRegistry.get_display_name("unknown_item"), "unknown_item", "unknown items should fall back to their id")
	expect_eq(ItemRegistry.get_display_name(""), "", "empty slot should display nothing")


func test_hotbar_ui() -> void:
	var ui: CanvasLayer = (load("res://scenes/ui/hotbar.tscn") as PackedScene).instantiate()
	root.add_child(ui)
	await process_frame
	expect(not ui.visible, "hotbar UI should be hidden without a bound hotbar")

	var hotbar := ItemContainer.new()
	root.add_child(hotbar)
	hotbar.set_slot(0, "rifle_ar15")
	ui.call("bind_hotbar", hotbar)
	var item_labels: Array[Label] = ui.get("item_labels")
	expect(ui.visible, "hotbar UI should show once bound")
	expect_eq(item_labels.size(), 3, "hotbar UI should build one panel per gun slot")
	expect_eq(item_labels[0].text, "M4A4", "first slot should show the rifle name")
	var panels: Array[PanelContainer] = ui.get("slot_panels")
	expect(panels[0].visible and not panels[1].visible and not panels[2].visible, "only equipped slots show")
	expect(is_slot_highlighted(ui, 0), "selected slot should be highlighted")

	hotbar.select_slot(2)
	expect(is_slot_highlighted(ui, 2), "highlight should follow the selected slot")
	expect(not is_slot_highlighted(ui, 0), "previous slot should lose the highlight")
	hotbar.set_slot(1, "rifle_ak74m")
	expect_eq(item_labels[1].text, "AK-74M", "UI should refresh when slots change")
	expect(panels[1].visible, "a newly equipped gun shows")
	hotbar.set_slot(3, "vest")
	expect_eq(item_labels.size(), 3, "armor doesn't show in the hotbar")

	expect(not ui.get("ammo_label").get_theme_stylebox("normal") is StyleBoxTexture, "the ammo is written straight over the game")

	ui.call("bind_hotbar", null)
	expect(not ui.visible, "unbinding should hide the hotbar UI")
	hotbar.select_slot(1)
	ui.free()
	hotbar.free()


func is_slot_highlighted(ui: CanvasLayer, index: int) -> bool:
	var panels: Array[PanelContainer] = ui.get("slot_panels")
	var style := panels[index].get_theme_stylebox("panel") as StyleBoxTexture
	return style != null and style.texture == HotbarUI.POUCH_SELECTED


func test_player_starts_with_rifle() -> void:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	await physics_frame
	fixture.players.spawn_player(0)
	var player: CharacterBody3D = fixture.players.get_player(0)
	var hotbar := player.get_node_or_null("Inventory") as ItemContainer
	expect(hotbar != null, "player should have an inventory")
	if hotbar != null:
		expect_eq(hotbar.get_slot_item(0), "rifle_ar15", "player should start with the AR-15 in slot 1")
		expect_eq(hotbar.selected_slot, 0, "rifle slot should be selected at spawn")
		await test_equip_and_holster(player, hotbar)
	fixture.game_root.free()


func test_equip_and_holster(player: CharacterBody3D, hotbar: ItemContainer) -> void:
	var equipment: EquipmentController = player.get_node("Equipment")
	var weapon: Firearm = equipment.get_equippable(0) as Firearm
	expect(weapon != null, "player should hold a weapon")
	expect(player.get("weapon_equipped"), "rifle should be equipped at spawn")
	expect(weapon.visible, "equipped rifle should be visible")
	expect(player.call("get_equipped_weapon") == weapon, "get_equipped_weapon should return the rifle")

	player.call("set_ads_active", true)
	hotbar.clear_slot(2)
	player.call("select_hotbar_slot", 2)
	expect(not player.get("weapon_equipped"), "selecting an empty slot should holster the rifle")
	expect(not weapon.visible, "holstered rifle should be hidden")
	expect(is_instance_valid(weapon) and weapon.is_inside_tree(), "the holstered rifle is kept (with its ammo)")
	expect(not player.get("ads_active"), "holstering should cancel aiming")
	expect(player.call("get_equipped_weapon") == null, "no weapon should be equipped while holstered")
	expect(not weapon.call("is_equipped_by", player), "weapon should report holstered wielder")
	await physics_frame
	expect(not weapon.call("fire_authoritatively"), "server should refuse to fire a holstered rifle")
	expect(not weapon.call("reload_authoritatively", 0), "server should refuse to reload a holstered rifle")

	player.call("submit_input", 100, Vector2.ZERO, 0.0, 0.0, false, false, true)
	expect(not player.get("server_ads_active"), "server should ignore ADS input while holstered")

	# Remote request path: OfflineMultiplayerPeer sender id 0 matches peer_id 0.
	player.call("request_hotbar_slot", 0)
	expect_eq(hotbar.selected_slot, 0, "server should accept the owner's slot request")
	expect(player.get("weapon_equipped"), "selecting the rifle slot should equip it again")
	expect(weapon.visible, "re-equipped rifle should be visible")
	expect(equipment.get_equippable(0) == weapon, "re-equipping brings back the same rifle")
	expect(weapon.call("fire_authoritatively"), "server should fire once the rifle is equipped again")

	player.set("peer_id", 7)
	player.call("request_hotbar_slot", 1)
	expect_eq(hotbar.selected_slot, 0, "server should ignore slot requests from another peer")
	player.set("peer_id", 0)
