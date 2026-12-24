extends "res://tests/test_case.gd"
## Bleeds, blood volume, and the gauze and tourniquet that stop them.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(_peer_id: int) -> void:
	pass
"""
const LIGHT := BleedingComponent.Severity.LIGHT
const HEAVY := BleedingComponent.Severity.HEAVY
const GAUZE_SLOT := ItemContainer.QUICK_SLOT_BASE + 2
const TOURNIQUET_SLOT := ItemContainer.QUICK_SLOT_BASE + 3

var fixture: RefCounted
var next_peer: int = 20


func run_tests() -> Variant:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	await physics_frame
	test_starting_backpack_spots()
	await test_hits_cause_bleeds()
	await test_bleed_damage_and_blood()
	await test_bleeding_out()
	await test_medical_items()
	await test_hotbar_shows_quick_items()
	fixture.dispose()
	return true


func spawn() -> CharacterBody3D:
	next_peer += 1
	fixture.players.spawn_player(next_peer)
	var player: CharacterBody3D = fixture.players.get_player(next_peer)
	await physics_frame
	(player.get_node("Equipment") as EquipmentController).switch_seconds = 0.0
	# Ticks are driven by hand.
	bleeding_of(player).set_physics_process(false)
	return player


func bleeding_of(player: Node) -> BleedingComponent:
	return player.get_node("Bleeding") as BleedingComponent


func part_health(player: Node, part_name: String) -> float:
	return float((player.get_node("Health") as HealthComponent).body_part_health[part_name])


## The real item files' starting positions must fit together (the fixture replaces them in memory).
func test_starting_backpack_spots() -> void:
	var backpack := SpatialContainer.new()
	root.add_child(backpack)
	for file_name in DirAccess.get_files_at(ItemRegistry.ITEMS_DIRECTORY):
		var item := ResourceLoader.load(
			ItemRegistry.ITEMS_DIRECTORY.path_join(file_name.trim_suffix(".remap")), "", ResourceLoader.CACHE_MODE_IGNORE
		) as ItemDefinition
		if item == null or item.starting_count <= 0 or not item.starting_in_backpack:
			continue
		var placed := SpatialItem.new(ItemInstanceIds.allocate(), item.id, item.starting_count)
		placed.set_transform_cm(item.starting_backpack_position_cm, 0.0)
		expect(backpack.add_item(placed), "%s has a free starting spot in the backpack" % item.id)
	expect_eq(backpack.count_item("gauze"), 2, "players start with two gauze")
	expect_eq(backpack.count_item("tourniquet"), 1, "and a tourniquet")
	backpack.free()


func test_hits_cause_bleeds() -> void:
	var player := await spawn()
	var bleeding := bleeding_of(player)
	var combat: CombatService = fixture.combat_service
	var stomach: Area3D = player.find_child("StomachHitbox", true, false)
	combat.apply_hitbox_damage(stomach, 1.0, 9)
	expect(bleeding.bleeds.is_empty(), "no bleed when the chance is 0")
	combat.light_bleed_chance = 1.0
	combat.apply_hitbox_damage(stomach, 1.0, 9)
	expect_eq(bleeding.get_severity("stomach"), LIGHT, "a hit opens a light bleed on the part it hit")
	combat.light_bleed_chance = 0.0
	combat.heavy_bleed_chance = 1.0
	combat.apply_hitbox_damage(stomach, 1.0, 9)
	expect_eq(bleeding.get_severity("stomach"), HEAVY, "a heavy bleed replaces a light one")
	combat.heavy_bleed_chance = 0.0
	expect(not bleeding.start_bleed("stomach", LIGHT), "a light bleed doesn't replace a heavy one")
	expect(not bleeding.start_bleed("tail", LIGHT), "unknown parts can't bleed")
	bleeding.reset()
	expect(bleeding.bleeds.is_empty(), "a reset stops the bleeding")


func test_bleed_damage_and_blood() -> void:
	var player := await spawn()
	var bleeding := bleeding_of(player)
	var health := player.get_node("Health") as HealthComponent
	expect_near(bleeding.blood_liters, 5.0, 0.001, "a player has 5 litres of blood")
	expect_near(bleeding.get_screen_saturation(), 1.0, 0.001, "full blood, full colour")
	bleeding.start_bleed("stomach", HEAVY)
	bleeding.start_bleed("left_leg", LIGHT)
	for _step in range(20):
		bleeding._physics_process(0.5)
	expect_near(part_health(player, "stomach"), health.stomach_max_health - 20.0, 0.01, "a heavy bleed costs its part 2 HP a second")
	expect_near(part_health(player, "left_leg"), health.leg_max_health - 5.0, 0.01, "a light bleed costs its part 0.5 HP a second")
	expect_near(part_health(player, "head"), health.head_max_health, 0.01, "other parts are untouched")
	expect_near(bleeding.blood_liters, 4.5, 0.001, "both bleeds drain blood")
	expect_near(bleeding.get_screen_saturation(), 0.8, 0.001, "the screen fades with the blood")
	bleeding.blood_liters = 1.0
	expect_near(bleeding.get_screen_saturation(), 0.0, 0.001, "the screen is grey with little blood")
	bleeding.reset()
	expect_near(bleeding.blood_liters, 5.0, 0.001, "a reset refills the blood")

	use_client_peer()
	bleeding.sync_bleeding({"head": HEAVY}, 3.0)
	expect_eq(bleeding.get_severity("head"), HEAVY, "the owner is told about bleeds")
	expect_near(bleeding.blood_liters, 3.0, 0.001, "and the blood left")
	expect(not bleeding.start_bleed("left_leg", LIGHT), "clients can't start bleeds")
	use_server_peer()


func test_bleeding_out() -> void:
	var player := await spawn()
	var peer_id := int(player.get("peer_id"))
	var health := player.get_node("Health") as HealthComponent
	var bleeding := bleeding_of(player)
	health.apply_body_part_damage("head", health.head_max_health - 2.0)
	bleeding.start_bleed("head", HEAVY, 77)
	bleeding.tick()
	expect(not health.is_finished(), "a head bled to exactly 0 is still alive")
	bleeding.tick()
	expect(health.is_finished(), "the next tick kills")
	expect_eq((fixture.game_root.get("eliminations") as Array).back(), [77, peer_id], "whoever caused the bleed gets the kill")
	expect(bleeding.bleeds.is_empty(), "a dead body stops bleeding")
	expect(not bleeding.start_bleed("left_leg", LIGHT), "and can't start again")


func test_medical_items() -> void:
	var player := await spawn()
	var bleeding := bleeding_of(player)
	var equipment: EquipmentController = player.get_node("Equipment")
	var hotbar: ItemContainer = player.get_node("Inventory")
	var backpack: SpatialContainer = player.get_node("Backpack")
	expect(not equipment.can_select(GAUZE_SLOT), "no gauze, nothing to draw")
	expect(equipment.give_bought(ItemRegistry.get_item("gauze"), 2), "gauze goes in the backpack")
	expect(equipment.give_bought(ItemRegistry.get_item("tourniquet"), 1), "so does a tourniquet")
	hotbar.select_slot(GAUZE_SLOT)
	var gauze := equipment.get_current() as MedicalItem
	expect(gauze != null, "the gauze quick slot puts gauze in hand")
	expect(not gauze.server_start_use(), "nothing to treat")
	bleeding.start_bleed("left_leg", HEAVY)
	expect(not gauze.server_start_use(), "gauze doesn't stop a heavy bleed")
	expect_eq(MedicalUseBar.get_label_text(gauze), "No light bleeding", "the prompt says so")
	bleeding.start_bleed("stomach", LIGHT)
	expect_eq(MedicalUseBar.get_label_text(gauze), "LMB  stop light bleeding", "the prompt offers it")

	gauze.set_physics_process(false)
	var click := EquipInput.new()
	click.primary_pressed = true
	gauze.handle_owner_input(click)
	expect(gauze.using, "left click starts using it")
	gauze._physics_process(1.5)
	expect_near(gauze.get_progress(), 0.5, 0.01, "half way after half the time")
	expect_eq(bleeding.get_severity("stomach"), LIGHT, "still bleeding meanwhile")
	var cancel := EquipInput.new()
	cancel.secondary_pressed = true
	gauze.handle_owner_input(cancel)
	expect(not gauze.using, "right click cancels")
	expect_eq(backpack.count_item("gauze"), 2, "cancelling keeps the item")

	expect(gauze.server_start_use(), "start over")
	hotbar.select_slot(0)
	expect(not gauze.using, "switching away cancels")
	hotbar.select_slot(GAUZE_SLOT)
	(player.get_node("State") as PlayerState).actions_locked = true
	expect(not gauze.server_start_use(), "not during freeze time")
	(player.get_node("State") as PlayerState).actions_locked = false
	expect(gauze.server_start_use(), "start again")
	gauze._physics_process(3.1)
	expect_eq(bleeding.get_severity("stomach"), BleedingComponent.Severity.NONE, "the light bleed stops")
	expect_eq(bleeding.get_severity("left_leg"), HEAVY, "the heavy one doesn't")
	expect_eq(backpack.count_item("gauze"), 1, "one gauze used")

	hotbar.select_slot(TOURNIQUET_SLOT)
	var tourniquet := equipment.get_current() as MedicalItem
	expect(tourniquet.server_start_use(), "a tourniquet treats the heavy bleed")
	tourniquet._physics_process(4.0)
	expect(tourniquet.using, "it takes longer than gauze")
	tourniquet._physics_process(1.1)
	expect(bleeding.bleeds.is_empty(), "the heavy bleed stops")
	expect_eq(backpack.count_item("tourniquet"), 0, "the tourniquet is used up")
	expect_eq(hotbar.selected_slot, 0, "with none left the gun comes back out")


func test_hotbar_shows_quick_items() -> void:
	var player := await spawn()
	var equipment: EquipmentController = player.get_node("Equipment")
	var ui: HotbarUI = (load("res://scenes/ui/hotbar.tscn") as PackedScene).instantiate()
	root.add_child(ui)
	ui.bind_hotbar(player.get_node("Inventory"), player.get_node("Backpack"))
	expect(ui.quick_panels[0].visible, "frags in the backpack show")
	expect(not ui.quick_panels[2].visible, "no gauze, no slot")
	equipment.give_bought(ItemRegistry.get_item("gauze"), 2)
	expect(ui.quick_panels[2].visible, "gauze shows once it is in the backpack")
	expect_eq(ui.quick_labels[2].text, "Gauze x2", "with its count")
	for number in range(1, 4 + ItemContainer.QUICK_ITEMS.size()):
		expect(InputMap.has_action("hotbar_%d" % number), "slot %d has a key" % number)
	ui.bind_hotbar(null)
	expect(not ui.visible, "and hides without a player")
	ui.free()
