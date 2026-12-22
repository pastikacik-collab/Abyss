extends "res://tests/test_case.gd"
## MP5SD: item and ammo data, the starting loadout, firing and reloading with 9mm, and the shop.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
func record_player_elimination(_killer_peer_id: int, _eliminated_peer_id: int) -> void:
	pass
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(_peer_id: int) -> String:
	return "Tester"
"""
const ITEM_ID := "smg_mp5sd"
const SLOT := 1

var fixture: RefCounted


func run_tests() -> Variant:
	test_items()
	test_held_scene()
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	await physics_frame
	await test_loadout_fire_and_reload()
	fixture.dispose()
	return true


func test_items() -> void:
	var item := ItemRegistry.get_item(ITEM_ID)
	expect(item != null, "the MP5SD is an item")
	if item == null:
		return
	expect_eq(item.kind, ItemDefinition.Kind.FIREARM, "a firearm")
	var definition := item.data as WeaponDefinition
	expect(definition != null and definition.ammo_item_id == "ammo_9mm", "it loads 9mm")
	expect(definition != null and definition.fire_mode == WeaponDefinition.FireMode.AUTOMATIC, "full auto")
	var ammo := ItemRegistry.get_item("ammo_9mm")
	expect(ammo != null and ammo.kind == ItemDefinition.Kind.AMMO, "9mm is an ammo item")
	expect(ammo != null and ammo.data is BulletDefinition, "with its own bullet")
	expect(BuyMenu.get_items_for_sale(ItemDefinition.Kind.FIREARM).has(item), "the buy screen sells the MP5SD")
	expect(BuyMenu.get_items_for_sale(ItemDefinition.Kind.AMMO).has(ammo), "and 9mm")


func test_held_scene() -> void:
	var held := ItemRegistry.get_item(ITEM_ID).equip_scene.instantiate()
	expect(held is Firearm, "the held scene is a firearm")
	for node_name in ["Model", "muzzle", "front_sight", "ejection_port"]:
		expect(held.get_node_or_null(node_name) != null, "it has %s" % node_name)
	for sound_name in ["ShotAudio", "ReloadAudio"]:
		var sound := held.get_node_or_null(sound_name) as AudioStreamPlayer3D
		expect(sound != null and sound.stream != null, "it has %s" % sound_name)
	held.free()


func test_loadout_fire_and_reload() -> void:
	fixture.players.spawn_player(1)
	var player: CharacterBody3D = fixture.players.get_player(1)
	var equipment := player.get_node("Equipment") as EquipmentController
	equipment.switch_seconds = 0.0
	await physics_frame
	var inventory := player.get_node("Inventory") as ItemContainer
	expect(ItemContainer.accepts_item(SLOT, ITEM_ID), "the MP5SD goes in a main slot")
	inventory.set_slot(SLOT, ITEM_ID)
	expect_eq(equipment.count_carried("ammo_9mm"), 60, "with 60 rounds of 9mm")
	inventory.select_slot(SLOT)
	var smg := equipment.get_current() as Firearm
	expect(smg != null, "selecting its slot puts it in hand")
	if smg == null:
		return
	expect_eq(smg.mechanism.get_round_count(), 30, "it comes with a full magazine")
	var now := Time.get_ticks_msec() + 1000
	expect(smg.fire_authoritatively(0, Vector3.ZERO, 0.0, 0.0, now), "it fires")
	expect_eq(smg.mechanism.get_round_count(), 29, "a round is used")
	expect(smg.request_reload(now + 100), "it reloads from the backpack")
	smg.advance(now + 5000)
	expect_eq(smg.mechanism.get_round_count(), 31, "topped up")
	expect_eq(equipment.count_carried("ammo_9mm"), 58, "with 9mm from the backpack (one more to chamber)")
	expect_eq(equipment.count_carried("ammo_556"), 60, "and none of the rifle ammo")
	fixture.projectile_service.active_projectiles.clear()
