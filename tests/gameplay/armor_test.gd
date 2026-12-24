extends "res://tests/test_case.gd"
## Body armor and the helmet: worn in their own slots, their class against a bullet's penetration
## decides what they stop. That wears down their durability; destroyed, they stay on.

const LIGHT := BleedingComponent.Severity.LIGHT
const ITEM_ID := "body_armor"
const HELMET_ID := "helmet"

var fixture: RefCounted
var next_peer: int = 40


func run_tests() -> Variant:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	await physics_frame
	test_classes()
	test_item()
	await test_class_against_penetration()
	await test_soaks_torso_damage()
	await test_spread_damage_and_blast()
	await test_bleeding()
	await test_condition_stays_with_the_item()
	await test_client_sync()
	test_helmet_item()
	await test_helmet_soaks_head_damage()
	await test_helmet_headshot_and_blast()
	await test_helmet_client_sync()
	fixture.dispose()
	return true


func spawn() -> CharacterBody3D:
	next_peer += 1
	fixture.players.spawn_player(next_peer)
	await physics_frame
	return fixture.players.get_player(next_peer)


func equip(player: CharacterBody3D, item_id: String = ITEM_ID) -> ArmorComponent:
	expect((player.get_node("Equipment") as EquipmentController).give_bought(ItemRegistry.get_item(item_id), 1), "%s can be given" % item_id)
	return player.get_node("Armor") as ArmorComponent


func is_plate_visible(player: CharacterBody3D) -> bool:
	return (player.find_child("ArmorPlate", true, false) as MeshInstance3D).visible


func is_helmet_visible(player: CharacterBody3D) -> bool:
	return (player.find_child("ArmorHelmet", true, false) as MeshInstance3D).visible


func test_classes() -> void:
	for case: Array in [
		[0.0, 0, 1.0], [0.0, 1, 0.0], [4.0, 1, 0.4], [10.0, 1, 1.0], [10.0, 2, 0.0],
		[35.0, 3, 1.0], [35.0, 4, 0.5], [35.0, 5, 0.0], [35.0, 6, 0.0],
		[42.0, 4, 1.0], [42.0, 5, 0.2], [42.0, 6, 0.0], [60.0, 6, 1.0],
	]:
		expect_near(ArmorComponent.get_let_through(case[0], case[1]), case[2], 0.001, "penetration %s against class %s" % [case[0], case[1]])
	for case: Array in [[75.0, 4], [45.0, 4], [44.0, 3], [1.0, 3], [0.0, 0]]:
		expect_eq(ArmorComponent.get_item_class(ITEM_ID, {ArmorComponent.STATE_KEY: case[0]}), case[1], "body armor class at %s durability" % case[0])
	expect_eq(ArmorComponent.get_item_class(HELMET_ID, {}), 3, "a new helmet is class 3")
	expect_eq(ArmorComponent.get_item_class("gauze", {}), 0, "other items have no class")


func test_class_against_penetration() -> void:
	var player := await spawn()
	var health := player.get_node("Health") as HealthComponent
	var armor := equip(player)
	var torso := health.torso_max_health
	health.apply_body_part_damage("torso", 10.0, 35.0)
	expect_near(float(health.body_part_health["torso"]), torso - 5.0, 0.01, "35 penetration gets half through class 4")
	expect_near(armor.get_durability("torso"), 70.0, 0.01, "the armor wears by what it stops")
	health.apply_body_part_damage("torso", 10.0, 31.0 - 0.5)
	expect_near(float(health.body_part_health["torso"]), torso - 6.0, 0.01, "at least 10% gets through as blunt damage")
	health.apply_body_part_damage("torso", 10.0, 42.0)
	expect_near(float(health.body_part_health["torso"]), torso - 16.0, 0.01, "42 goes clean through")
	expect_near(armor.get_durability("torso"), 61.0, 0.01, "without wearing it")
	health.apply_body_part_damage("torso", 20.0, 18.0)
	expect_near(armor.get_durability("torso"), 43.0, 0.01, "a stopped bullet wears it by 90%")
	expect_eq(armor.get_armor_class("torso"), 3, "below 60% it is one class lower")
	health.apply_body_part_damage("torso", 10.0, 35.0)
	expect_near(float(health.body_part_health["torso"]), torso - 28.0, 0.01, "so 35 now goes clean through")
	health.apply_body_part_damage("torso", 3.0)
	expect_near(float(health.body_part_health["torso"]), torso - 31.0, 0.01, "a bleed ignores armor")
	expect_near(armor.get_durability("torso"), 43.0, 0.01, "and leaves it alone")


func test_item() -> void:
	var item := ItemRegistry.get_item(ITEM_ID)
	expect(item != null, "body armor is an item")
	expect_eq(item.price, 1000, "it costs $1000")
	expect(BuyMenu.get_items_for_sale(ItemDefinition.Kind.ARMOR).has(item), "the buy screen sells it")
	expect(ItemPricesScreen.get_items_for_sale().has(item), "and admins can change its price")
	for index in range(ItemContainer.SLOT_KINDS.size()):
		expect_eq(ItemContainer.accepts_item(index, ITEM_ID), index == ArmorComponent.get_slot("torso"), "it only fits the armor slot (%d)" % index)
	expect_near(ArmorComponent.get_item_maximum_durability(ITEM_ID), 75.0, 0.01, "it soaks up 75 damage")
	expect_near(ArmorComponent.get_item_maximum_durability("gauze"), 0.0, 0.01, "other items are no armor")
	var menu := BuyMenu.new()
	root.add_child(menu)
	expect(menu.buttons.has(ITEM_ID), "it has a buy button")
	menu.free()


func test_soaks_torso_damage() -> void:
	var player := await spawn()
	var health := player.get_node("Health") as HealthComponent
	var armor := player.get_node("Armor") as ArmorComponent
	expect_near(armor.get_durability("torso"), 0.0, 0.01, "players spawn without armor")
	expect(not is_plate_visible(player), "and without a plate")
	health.apply_body_part_damage("torso", 10.0)
	var torso := health.torso_max_health - 10.0
	expect_near(float(health.body_part_health["torso"]), torso, 0.01, "unarmored, the torso takes the damage")

	equip(player)
	expect_eq((player.get_node("Inventory") as ItemContainer).get_slot_item(ArmorComponent.get_slot("torso")), ITEM_ID, "bought armor is put on")
	expect_near(armor.get_durability("torso"), 75.0, 0.01, "undamaged")
	expect(is_plate_visible(player), "the plate shows")
	var reported: Array[float] = []
	armor.armor_changed.connect(func() -> void: reported.append(armor.get_durability("torso")))
	expect(health.apply_body_part_damage("torso", 50.0, 0.0), "a hit on the armor counts as a hit")
	expect_near(armor.get_durability("torso"), 30.0, 0.01, "the armor stops 90% of it")
	expect_near(reported.back(), 30.0, 0.01, "and reports what is left")
	expect_near(float(health.body_part_health["torso"]), torso - 5.0, 0.01, "the torso behind it takes the blunt damage")
	health.apply_body_part_damage("stomach", 5.0)
	health.apply_body_part_damage("head", 5.0)
	expect_near(armor.get_durability("torso"), 30.0, 0.01, "it only covers the torso")
	health.apply_body_part_damage("torso", 40.0, 0.0)
	expect_near(float(health.body_part_health["torso"]), torso - 15.0, 0.01, "what it has no durability for goes through")
	expect_eq((player.get_node("Inventory") as ItemContainer).get_slot_item(ArmorComponent.get_slot("torso")), ITEM_ID, "destroyed armor stays on")
	expect_near(armor.get_durability("torso"), 0.0, 0.01, "with nothing left")
	expect(is_plate_visible(player), "and still shows")
	health.apply_body_part_damage("torso", 5.0, 0.0)
	expect_near(float(health.body_part_health["torso"]), torso - 20.0, 0.01, "but protects no more")
	var equipment := player.get_node("Equipment") as EquipmentController
	expect_eq(equipment.count_towards_limit(ITEM_ID), 0, "it doesn't count towards the buy limit")
	equip(player)
	expect_near(armor.get_durability("torso"), 75.0, 0.01, "new armor replaces it")
	expect_eq(equipment.count_carried(ITEM_ID), 1, "the destroyed one is gone")
	expect_eq(equipment.count_towards_limit(ITEM_ID), 1, "and the new one counts")
	expect(not player.get_node("State").get("status") == PlayerState.LifeStatus.ELIMINATED, "the player lives")


func test_spread_damage_and_blast() -> void:
	var player := await spawn()
	var health := player.get_node("Health") as HealthComponent
	var armor := equip(player)
	health.apply_damage(40.0)
	expect_near(armor.get_durability("torso"), 65.0, 0.01, "the torso's share of spread damage hits the armor")
	expect_near(health.current_health, health.maximum_health - 30.0, 0.01, "the other parts take only their own share")
	expect(health.destroy_body_part("torso") and health.is_finished(), "a blast kills through armor")
	expect_near(armor.get_durability("torso"), 0.0, 0.01, "and destroys it")


func test_bleeding() -> void:
	var player := await spawn()
	var bleeding := player.get_node("Bleeding") as BleedingComponent
	bleeding.set_physics_process(false)
	equip(player)
	var combat: CombatService = fixture.combat_service
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	combat.light_bleed_chance = 1.0
	expect(combat.apply_hitbox_damage(torso, 40.0, 9, 25.0), "a hit on armor is a hit")
	expect(bleeding.bleeds.is_empty(), "armor that stops a bullet prevents the bleed")
	combat.apply_hitbox_damage(torso, 10.0, 9, 35.0)
	expect_eq(bleeding.get_severity("torso"), LIGHT, "a hit going through can bleed")
	combat.light_bleed_chance = 0.0


func test_condition_stays_with_the_item() -> void:
	var player := await spawn()
	var armor := equip(player)
	var inventory := player.get_node("Inventory") as ItemContainer
	armor.absorb("torso", 55.0)
	var stack := inventory.take_stack(ArmorComponent.get_slot("torso"))
	expect_near(armor.get_durability("torso"), 0.0, 0.01, "taking it off leaves no armor")
	expect(not is_plate_visible(player), "nor a plate")
	expect_eq(BackpackWindow.get_item_text(stack), "Body armor\n20/75", "the backpack shows its condition")
	expect((player.get_node("Equipment") as EquipmentController).take_in(stack), "it can be picked up again")
	expect_near(armor.get_durability("torso"), 20.0, 0.01, "as damaged as before")


func test_client_sync() -> void:
	var player := await spawn()
	var armor := player.get_node("Armor") as ArmorComponent
	var inventory := player.get_node("Inventory") as ItemContainer
	use_client_peer()
	inventory.sync_slot(ArmorComponent.get_slot("torso"), ITEM_ID, 1, {ArmorComponent.STATE_KEY: 35.0}, 9001)
	expect_near(armor.get_durability("torso"), 35.0, 0.01, "clients are told the armor left")
	expect(is_plate_visible(player), "and show the plate")
	expect_near(armor.absorb("torso", 10.0), 10.0, 0.01, "but can't use it up themselves")
	expect_near(armor.get_durability("torso"), 35.0, 0.01, "so it is unchanged")
	inventory.sync_slot(ArmorComponent.get_slot("torso"), "", 0, {}, 0)
	expect(not is_plate_visible(player), "the plate goes when the server says so")
	use_server_peer()


func test_helmet_item() -> void:
	var item := ItemRegistry.get_item(HELMET_ID)
	expect(item != null, "the helmet is an item")
	expect_eq(item.price, 600, "it costs $600")
	expect(BuyMenu.get_items_for_sale(ItemDefinition.Kind.ARMOR).has(item), "the buy screen sells it")
	for index in range(ItemContainer.SLOT_KINDS.size()):
		expect_eq(ItemContainer.accepts_item(index, HELMET_ID), index == ArmorComponent.get_slot("head"), "it only fits the helmet slot (%d)" % index)
	expect_near(ArmorComponent.get_item_maximum_durability(HELMET_ID), 50.0, 0.01, "it soaks up 50 damage")
	expect_eq(ArmorComponent.get_slot("stomach"), -1, "nothing protects the stomach")


func test_helmet_soaks_head_damage() -> void:
	var player := await spawn()
	var health := player.get_node("Health") as HealthComponent
	var inventory := player.get_node("Inventory") as ItemContainer
	expect(not is_helmet_visible(player), "players spawn without a helmet")
	var armor := equip(player, HELMET_ID)
	expect_eq(inventory.get_slot_item(ArmorComponent.get_slot("head")), HELMET_ID, "a bought helmet is put on")
	expect(is_helmet_visible(player), "the helmet shows")
	expect(not is_plate_visible(player), "but no chest plate")
	health.apply_body_part_damage("head", 40.0, 0.0)
	expect_near(armor.get_durability("head"), 14.0, 0.01, "it takes a hit to the head")
	expect_near(float(health.body_part_health["head"]), health.head_max_health - 4.0, 0.01, "the head takes only blunt damage")
	health.apply_body_part_damage("torso", 5.0)
	expect_near(armor.get_durability("head"), 14.0, 0.01, "it doesn't cover the torso")
	expect_near(float(health.body_part_health["torso"]), health.torso_max_health - 5.0, 0.01, "which is hurt")
	equip(player)
	health.apply_body_part_damage("head", 20.0, 0.0)
	expect_near(float(health.body_part_health["head"]), health.head_max_health - 10.0, 0.01, "what it can't take goes through")
	expect_eq(inventory.get_slot_item(ArmorComponent.get_slot("head")), HELMET_ID, "a destroyed helmet stays on")
	expect(is_helmet_visible(player), "and still shows")
	expect_near(armor.get_durability("torso"), 75.0, 0.01, "body armor worn with it is untouched")
	expect(is_plate_visible(player), "and still shows")


func test_helmet_headshot_and_blast() -> void:
	var player := await spawn()
	var health := player.get_node("Health") as HealthComponent
	var bleeding := player.get_node("Bleeding") as BleedingComponent
	bleeding.set_physics_process(false)
	var armor := equip(player, HELMET_ID)
	var combat: CombatService = fixture.combat_service
	combat.light_bleed_chance = 1.0
	expect(combat.apply_hitbox_damage(player.find_child("HeadHitbox", true, false) as Area3D, 10.0, 9, 18.0), "a headshot hits")
	combat.light_bleed_chance = 0.0
	expect_near(armor.get_durability("head"), 32.0, 0.01, "the helmet stops 90% of the doubled headshot damage")
	expect(bleeding.bleeds.is_empty(), "and prevents the bleed")
	expect(health.destroy_body_part("head") and health.is_finished(), "a blast kills through a helmet")
	expect_near(armor.get_durability("head"), 0.0, 0.01, "and destroys it")


func test_helmet_client_sync() -> void:
	var player := await spawn()
	var armor := player.get_node("Armor") as ArmorComponent
	var inventory := player.get_node("Inventory") as ItemContainer
	use_client_peer()
	inventory.sync_slot(ArmorComponent.get_slot("head"), HELMET_ID, 1, {ArmorComponent.STATE_KEY: 12.0}, 9002)
	expect_near(armor.get_durability("head"), 12.0, 0.01, "clients are told what the helmet has left")
	expect(is_helmet_visible(player), "and show it")
	inventory.sync_slot(ArmorComponent.get_slot("head"), HELMET_ID, 1, {ArmorComponent.STATE_KEY: 0.0}, 9002)
	expect(is_helmet_visible(player) and armor.get_durability("head") <= 0.0, "also once destroyed")
	inventory.sync_slot(ArmorComponent.get_slot("head"), "", 0, {}, 0)
	expect(not is_helmet_visible(player), "until the server says it was taken off")
	use_server_peer()
