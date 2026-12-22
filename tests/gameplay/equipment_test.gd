extends "res://tests/test_case.gd"
## Item registry and the equip pipeline: items as data, one held instance per slot, input routing.

var fixture: RefCounted


func run_tests() -> Variant:
	test_item_registry()
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	await physics_frame
	await test_starting_loadout_and_equip()
	await test_new_item_from_data_only()
	await test_slot_changes_and_names()
	await test_input_routing()
	await test_respawn_keeps_moved_guns_single()
	fixture.dispose()
	return true


func test_item_registry() -> void:
	var rifle := ItemRegistry.get_item("rifle_ar15")
	expect(rifle != null, "the rifle is loaded from resources/items")
	if rifle != null:
		expect_eq(rifle.display_name, "M4A4", "the rifle's name comes from its item file")
		expect_eq(rifle.kind, ItemDefinition.Kind.FIREARM, "the rifle is a firearm")
		expect(rifle.data is WeaponDefinition, "the rifle's data is its weapon tuning")
		expect(rifle.is_equippable() and not rifle.is_stackable(), "the rifle is held, one per slot")
	var frag := ItemRegistry.get_item("grenade_frag")
	expect(frag != null and frag.is_stackable() and frag.data is GrenadeDefinition, "frags stack and carry grenade tuning")
	expect(ItemRegistry.get_item("no_such_item") == null, "unknown ids give null")
	expect_eq(ItemRegistry.get_display_name("grenade_smoke"), "Smoke", "display names come from the registry")
	var ids: Array[String] = []
	for item in ItemRegistry.get_all():
		ids.append(item.id)
	var sorted := ids.duplicate()
	sorted.sort()
	expect_eq(ids, sorted, "get_all is sorted by id, so every peer sees the same order")
	var duplicate_item := ItemDefinition.new()
	duplicate_item.id = "rifle_ar15"
	expect(not ItemRegistry.register(duplicate_item), "an id can't be registered twice")


func spawn(peer_id: int) -> CharacterBody3D:
	fixture.players.spawn_player(peer_id)
	var player: CharacterBody3D = fixture.players.get_player(peer_id)
	await physics_frame
	return player


func test_starting_loadout_and_equip() -> void:
	var player := await spawn(31)
	var hotbar: ItemContainer = player.get_node("Inventory")
	var equipment: EquipmentController = player.get_node("Equipment")
	expect_eq(hotbar.get_hotbar_snapshot(), ["rifle_ar15", "rifle_ak74m", ""] as Array[String],
		"the starting loadout comes from the items' starting slots")
	var rifle := equipment.get_current()
	expect(rifle is Firearm, "the rifle is in hand at spawn")
	expect(equipment.is_switch_done(), "the item you spawn with is ready at once")
	expect_eq(rifle.name, "Slot0_rifle_ar15", "held items are named by slot and item, the same on every peer")
	expect(rifle.get_parent().name == "Weapon", "guns hang from the weapon grip")
	expect(equipment.get_equippable(1) == null, "items are only built once their slot is selected")

	var frag_slot := ItemContainer.QUICK_SLOT_BASE
	hotbar.select_slot(frag_slot)
	var frag := equipment.get_current()
	expect(frag is GrenadeThrower and frag.visible, "selecting the frag quick slot puts a frag in hand")
	expect(frag.get_parent().name == "left_hand_bone", "grenades hang from the hand itself")
	expect(not rifle.visible and is_instance_valid(rifle), "the rifle is hidden but kept")
	expect(player.get_equipped_weapon() == null, "no gun is equipped while holding a frag")

	# The rifle keeps its ammo while put away.
	hotbar.select_slot(0)
	var weapon := rifle as Firearm
	weapon.mechanism.last_shot_msec = -1
	expect(not equipment.is_switch_done(), "bringing the rifle back out takes a moment")
	expect(not weapon.fire_authoritatively(), "the rifle can't fire while it is coming out")
	expect(not weapon.reload_authoritatively(0), "or reload")
	expect(equipment.is_switch_done(Time.get_ticks_msec() + int(equipment.switch_seconds * 1000.0)), "the switch is done after switch_seconds")
	equipment.finish_switch()
	expect(weapon.fire_authoritatively(), "the rifle fires")
	var rounds_after_shot: int = weapon.mechanism.get_round_count()
	hotbar.select_slot(1)
	hotbar.select_slot(0)
	expect(equipment.get_current() == weapon, "switching back brings the same rifle")
	expect_eq(weapon.mechanism.get_round_count(), rounds_after_shot, "the rifle keeps its ammo while put away")


func test_new_item_from_data_only() -> void:
	# A second gun made only from data: an item pointing at an existing gun scene and tuning.
	var pistol := ItemDefinition.new()
	pistol.id = "test_pistol"
	pistol.display_name = "Test Pistol"
	pistol.kind = ItemDefinition.Kind.FIREARM
	pistol.equip_scene = load("res://scenes/weapons/rifle_ar15.tscn")
	pistol.data = load("res://resources/weapons/test_weapon.tres")
	expect(ItemRegistry.register(pistol), "a new item can be registered")
	var player := await spawn(32)
	var hotbar: ItemContainer = player.get_node("Inventory")
	var equipment: EquipmentController = player.get_node("Equipment")
	hotbar.set_slot(2, "test_pistol")
	hotbar.select_slot(2)
	var held := equipment.get_current()
	expect(held is Firearm and held.name == "Slot2_test_pistol", "a data-only item is held without code changes")
	expect(player.get_equipped_weapon() == held, "the player treats it as the equipped gun")
	expect(player.weapon_equipped, "weapon_equipped follows any gun, not just the AR-15")
	ItemRegistry.unregister("test_pistol")


func test_slot_changes_and_names() -> void:
	var player := await spawn(33)
	var hotbar: ItemContainer = player.get_node("Inventory")
	var equipment: EquipmentController = player.get_node("Equipment")
	hotbar.select_slot(1)
	var ak := equipment.get_current()
	expect(ak is Firearm, "slot 2 holds the AK")
	# The slot's item changes: the old held item goes, a new one takes the same slot.
	hotbar.set_slot(1, "smg_mp5sd", 1)
	var replacement := equipment.get_current()
	expect(not is_instance_valid(ak) or not ak.is_inside_tree(), "the old held item leaves when its slot changes")
	expect(replacement is Firearm and replacement.item.id == "smg_mp5sd", "the new item is held instead")
	expect_eq(replacement.name, "Slot1_smg_mp5sd", "the replacement is named after its slot and item")
	# Emptying the slot leaves the hand empty.
	hotbar.clear_slot(1)
	expect(equipment.get_current() == null, "an empty slot holds nothing")
	expect(equipment.get_equippable(1) == null, "the emptied slot's held item is removed")
	# Items that can't be held select fine but put nothing in hand.
	hotbar.set_slot(2, "medkit")
	hotbar.select_slot(2)
	expect(equipment.get_current() == null, "unknown or non-equippable items put nothing in hand")


## A starting gun the player moved between a slot and the backpack is refilled there, not doubled.
func test_respawn_keeps_moved_guns_single() -> void:
	var player := await spawn(35)
	var hotbar: ItemContainer = player.get_node("Inventory")
	var backpack: SpatialContainer = player.get_node("Backpack")
	var equipment: EquipmentController = player.get_node("Equipment")
	var stack := hotbar.take_stack(1)
	stack.state = {"chamber": "", "magazine": []}
	expect(equipment.lay_in_backpack(stack), "the AK goes in the backpack")
	equipment.reset_loadout()
	expect_eq(equipment.count_carried("rifle_ak74m"), 1, "after a respawn there is still one AK")
	expect_eq(hotbar.get_slot_item(1), "", "where the player put it")
	expect_eq(backpack.get_item(stack.instance_id).state, {}, "loaded again")


func test_input_routing() -> void:
	var player := await spawn(34)
	var equipment: EquipmentController = player.get_node("Equipment")
	var weapon := equipment.get_current() as Firearm
	weapon.mechanism.last_shot_msec = -1
	var before: int = weapon.mechanism.get_round_count()
	var input := EquipInput.new()
	input.primary_pressed = true
	input.primary_down = true
	weapon.handle_owner_input(input)
	expect_eq(weapon.mechanism.get_round_count(), before - 1, "left click fires the held gun")
	expect(weapon.supports_ads(), "guns aim down sights")
	expect(equipment.current_supports_ads(), "the equipment reports ADS for a held gun")
	player.get_node("Inventory").select_slot(ItemContainer.QUICK_SLOT_BASE)
	expect(not equipment.current_supports_ads(), "grenades don't aim down sights")
	player.set_ads_active(true)
	player.get_node("Inventory").select_slot(0)
	player.get_node("Inventory").select_slot(ItemContainer.QUICK_SLOT_BASE)
	expect(not player.ads_active, "switching to a grenade drops out of ADS")

	# The shot sound plays at the volume set in the rifle scene, with only a little variation.
	var rifle_scene: Node = (load(weapon.scene_file_path) as PackedScene).instantiate()
	var scene_shot := rifle_scene.get_node("ShotAudio") as AudioStreamPlayer3D
	expect_near(weapon.shot_base_volume_db, scene_shot.volume_db, 0.001, "the shot keeps the scene's volume as its base")
	expect_near(weapon.shot_base_pitch_scale, scene_shot.pitch_scale, 0.001, "the shot keeps the scene's pitch as its base")
	rifle_scene.free()
	var random := RandomNumberGenerator.new()
	random.seed = 7
	for _shot in range(50):
		var variation := Firearm.get_shot_audio_variation(random)
		if absf(variation.y) > 1.2 or variation.x < 0.96 or variation.x > 1.04:
			expect(false, "per-shot variation stays within ±1.2 dB and ±4% pitch")
			break
