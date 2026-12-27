extends "res://tests/test_case.gd"
## The knife: always there on key 4 (it is in no slot, so it can't be lost), the keys after it,
## and its swings: damage on a hit within reach, nothing out of reach or through a wall, and the
## cooldown between swings.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(_peer_id: int) -> String:
	return "Tester"
"""

## Aimed a little down: the test dummies are shorter than a player's eye.
const PITCH := -0.35

var fixture: RefCounted


func run_tests() -> Variant:
	test_keys()
	test_item()
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	await physics_frame
	await test_always_in_hand()
	await test_swings()
	await test_hits_players()
	fixture.dispose()
	return true


func test_keys() -> void:
	expect_eq(ItemContainer.get_selection_key_count(3), 8, "keys 1 to 8 select something")
	var selections: Array[int] = []
	for number in range(8):
		selections.append(ItemContainer.get_selection_for_key(number, 3))
	expect_eq(selections, [0, 1, 2, ItemContainer.KNIFE_SLOT, 100, 101, 102, 103], "1-2 main guns, 3 pistol, 4 knife, 5-8 grenades and medical")
	expect(InputMap.has_action("hotbar_8"), "key 8 is bound")
	expect(ItemContainer.is_knife_slot(ItemContainer.KNIFE_SLOT), "the knife has its own slot")
	expect(not ItemContainer.is_quick_slot(ItemContainer.KNIFE_SLOT), "which is no quick slot")


func test_item() -> void:
	var knife := ItemRegistry.get_item(ItemContainer.KNIFE_ITEM)
	expect(knife != null, "the knife is an item")
	expect(knife.is_equippable(), "that can be held")
	expect_eq(knife.price, 0, "it is not sold")
	expect_eq(knife.starting_count, 0, "and not carried: it has a slot of its own")
	expect_eq(knife.equip_slot, ItemDefinition.EquipSlot.NONE, "no equipment slot takes it")
	expect(not BuyMenu.get_items_for_sale(ItemDefinition.Kind.FIREARM).has(knife), "the shop doesn't list it")


func fresh_player(peer_id: int, spot: Vector3) -> CharacterBody3D:
	var registry: Node3D = fixture.players
	if registry.get_player(peer_id) != null:
		registry.call("remove_player", peer_id)
	registry.respawn_peers([peer_id] as Array[int])
	var player: CharacterBody3D = registry.get_player(peer_id)
	player.global_position = spot
	(player.get_node("Equipment") as EquipmentController).switch_seconds = 0.0
	return player


func draw_knife(player: CharacterBody3D) -> Knife:
	var inventory := player.get_node("Inventory") as ItemContainer
	inventory.select_slot(ItemContainer.KNIFE_SLOT)
	return (player.get_node("Equipment") as EquipmentController).get_current() as Knife


func test_always_in_hand() -> void:
	var player := fresh_player(40, Vector3(0.0, 0.0, 0.0))
	var equipment := player.get_node("Equipment") as EquipmentController
	expect(equipment.can_select(ItemContainer.KNIFE_SLOT), "a fresh player can draw the knife")
	var knife := draw_knife(player)
	expect(knife != null, "key 4 puts the knife in hand")
	var pose := player.get("body").call("get_pose") as CharacterPose
	expect_eq(pose.hold, CharacterPose.Hold.KNIFE, "gripped in the fist")
	expect(not pose.is_first_person, "seen by others (no camera here)")
	expect(pose.place_hands(Vector3.ZERO).origin.is_equal_approx(CharacterPose.KNIFE_WORLD_HANDS), "it is held low in front of the chest")
	pose.is_first_person = true
	expect(pose.place_hands(Vector3.ZERO).origin.is_equal_approx(CharacterPose.KNIFE_HANDS), "its owner holds it up in view")
	pose.is_first_person = false
	# The knife turns its blade in its own _process, after this signal.
	await process_frame
	await process_frame
	expect((knife.get_node("Model") as Node3D).basis.is_equal_approx(Basis.IDENTITY), "seen by others the blade goes straight on from the hand")
	expect(not knife.first_person_tilt.is_equal_approx(Basis.IDENTITY), "its owner sees it tilted up")
	knife.swing(false)
	expect(pose.slash_time_left > 0.0, "a slash swings the arm")
	expect(not CharacterPose.sample_swing(CharacterPose.SLASH_KEYS, 0.55).is_equal_approx(Transform3D.IDENTITY), "across the view")
	expect(CharacterPose.sample_swing(CharacterPose.SLASH_KEYS, 1.0).is_equal_approx(Transform3D.IDENTITY), "and back to where it was")
	knife.server_next_swing_msec = 0
	expect_eq(equipment.count_carried(ItemContainer.KNIFE_ITEM), 0, "it isn't in the inventory or the backpack")
	(player.get_node("Inventory") as ItemContainer).select_slot(0)
	expect(not (equipment.get_current() is Knife), "a gun slot puts it away")
	(player.get_node("Backpack") as SpatialContainer).clear()
	for slot in range(5):
		(player.get_node("Inventory") as ItemContainer).clear_slot(slot)
	expect(draw_knife(player) != null, "with nothing else left, the knife is still there")
	player = fresh_player(40, Vector3.ZERO)
	expect(draw_knife(player) != null, "and after a respawn")
	fixture.players.call("remove_player", 40)
	await physics_frame


func lost_health(dummy: CharacterBody3D) -> float:
	var health := dummy.get_node("Health") as HealthComponent
	return health.maximum_health - health.current_health


## A bot dummy straight ahead of the player, at this distance.
func dummy_ahead(player: CharacterBody3D, distance: float) -> CharacterBody3D:
	var direction := GrenadeThrower.get_throw_direction(float(player.call("get_effective_aim_yaw")), 0.0)
	direction.y = 0.0
	return fixture.add_target_dummy(player.global_position + direction.normalized() * distance, false, true)


func test_swings() -> void:
	var player := fresh_player(41, Vector3(0.0, 0.0, 0.0))
	await physics_frame
	var knife := draw_knife(player)
	var yaw: float = player.call("get_effective_aim_yaw")
	var dummy := dummy_ahead(player, 1.0)
	await physics_frame
	await physics_frame
	expect(knife.server_swing(false, yaw, PITCH, 10000) != null, "a slash hits what is right in front")
	expect_near(lost_health(dummy), knife.slash_damage, 0.01, "for the slash damage")
	expect(knife.server_swing(false, yaw, PITCH, 10100) == null, "the next swing must wait")
	expect_near(lost_health(dummy), knife.slash_damage, 0.01, "so it does nothing")
	expect(knife.server_swing(true, yaw, PITCH, 11000) != null, "after the cooldown a stab hits")
	expect_near(lost_health(dummy), knife.slash_damage + knife.stab_damage, 0.01, "harder")
	expect(knife.server_swing(true, yaw, PITCH, 11500) == null, "a stab waits longer")
	dummy.free()

	var far := dummy_ahead(player, knife.reach + 1.0)
	await physics_frame
	await physics_frame
	expect(knife.server_swing(false, yaw, PITCH, 20000) == null, "out of reach it misses")
	expect_near(lost_health(far), 0.0, 0.01, "and does no damage")
	far.free()

	var behind_wall := dummy_ahead(player, 1.4)
	var direction := GrenadeThrower.get_throw_direction(yaw, 0.0)
	fixture.add_wall(player.global_position + direction * 0.7 + Vector3.UP, Vector3(2.0, 3.0, 0.1), Vector3(0.0, yaw, 0.0))
	await physics_frame
	await physics_frame
	expect(knife.server_swing(false, yaw, PITCH, 30000) == null, "a wall stops the blade")
	expect_near(lost_health(behind_wall), 0.0, 0.01, "so nothing behind it is hurt")

	(player.get_node("Inventory") as ItemContainer).select_slot(0)
	expect(knife.server_swing(false, yaw, PITCH, 40000) == null, "a knife not in hand can't swing")


func test_hits_players() -> void:
	var attacker := fresh_player(43, Vector3(20.0, 0.0, 0.0))
	await physics_frame
	var knife := draw_knife(attacker)
	var yaw: float = attacker.call("get_effective_aim_yaw")
	var direction := GrenadeThrower.get_throw_direction(yaw, 0.0)
	var victim := fresh_player(44, attacker.global_position + direction * 0.9)
	var health := victim.get_node("Health") as HealthComponent
	var before := health.body_part_health.duplicate()
	await physics_frame
	await physics_frame
	var hit: Object = knife.server_swing(false, yaw, 0.0, 50000)
	expect(hit is Area3D and (hit as Node).is_in_group("player_hitboxes"), "a slash at eye height hits a player's body part")
	var hurt := false
	for part in before:
		if float(health.body_part_health.get(part, 0.0)) < float(before[part]):
			hurt = true
	expect(hurt or health.current_health <= 0.0, "and hurts it")
	expect((victim.get_node("State") as PlayerState).is_active(), "one hit doesn't kill")
	expect(knife.stab_damage > knife.slash_damage, "a stab hurts a little more than a slash")
	expect(knife.stab_damage * 2.0 <= health.head_max_health, "even a stab to the head (x2) leaves it alive")
