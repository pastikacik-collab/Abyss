extends "res://tests/test_case.gd"
## RPG-7: the item, firing (one use), the rocket's straight flight, impact explosion, self-destruct
## and sound wiring.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(_peer_id: int) -> String:
	return "Tester"
"""
const ALIVE := PlayerState.LifeStatus.ALIVE
const ITEM_ID := "launcher_rpg7"
const SLOT := 4

var fixture: RefCounted


func run_tests() -> Variant:
	test_item()
	await setup_world()
	await test_fire_uses_it_up()
	await test_flies_straight_and_explodes_on_impact()
	await test_self_destructs()
	test_sound_wiring()
	await test_trail()
	fixture.dispose()
	return true


func setup_world() -> void:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	await physics_frame


func fresh_player(peer_id: int, spot: Vector3) -> CharacterBody3D:
	var registry: Node3D = fixture.players
	if registry.get_player(peer_id) != null:
		registry.call("remove_player", peer_id)
	registry.respawn_peers([peer_id] as Array[int])
	var player: CharacterBody3D = registry.get_player(peer_id)
	player.global_position = spot
	(player.get_node("Equipment") as EquipmentController).switch_seconds = 0.0
	return player


## Puts a launcher in the player's last hotbar slot and selects it.
func arm(player: CharacterBody3D) -> RocketLauncher:
	var inventory := player.get_node("Inventory") as ItemContainer
	inventory.set_slot(SLOT, ITEM_ID, 1, {}, ItemInstanceIds.allocate())
	inventory.select_slot(SLOT)
	return (player.get_node("Equipment") as EquipmentController).get_equippable(SLOT) as RocketLauncher


func rockets() -> Array[Rocket]:
	var result: Array[Rocket] = []
	for child in fixture.grenades.get_children():
		if child is Rocket and not child.is_queued_for_deletion():
			result.append(child)
	return result


func clear_rockets() -> void:
	for child in fixture.grenades.get_children():
		if child is RigidBody3D:
			child.free()


func test_item() -> void:
	var item := ItemRegistry.get_item(ITEM_ID)
	expect(item != null, "the RPG-7 is an item")
	if item == null:
		return
	expect_eq(item.kind, ItemDefinition.Kind.FIREARM, "it sits with the weapons")
	expect(item.price > 0, "it is for sale")
	expect_eq(item.max_stack, 1, "one per slot")
	expect(item.equip_scene != null, "it can be held")
	var definition := item.data as GrenadeDefinition
	expect(definition != null and definition.kind == GrenadeDefinition.Kind.ROCKET, "its data is a rocket")
	expect(definition != null and definition.scene != null, "with a rocket scene")
	expect(BuyMenu.get_items_for_sale(ItemDefinition.Kind.FIREARM).has(item), "the buy screen lists it")


func test_fire_uses_it_up() -> void:
	clear_rockets()
	var player := fresh_player(1, Vector3(0.0, 0.0, 40.0))
	var launcher := arm(player)
	expect(launcher != null and launcher.visible, "selecting the slot puts the launcher in hand")
	if launcher == null:
		return
	expect((player.get_node("Equipment") as EquipmentController).current_supports_ads(), "right click aims down sights with it")
	expect(launcher.get_node_or_null("Model/LoadedRocket") != null, "a rocket sits in the muzzle")
	expect(launcher.server_fire(0.0, 0.0), "left click fires")
	var flying := rockets()
	expect_eq(flying.size(), 1, "one rocket flies")
	var inventory := player.get_node("Inventory") as ItemContainer
	expect_eq(inventory.get_slot_item(SLOT), ITEM_ID, "the empty launcher stays in hand for now")
	expect(launcher.is_spent(), "but it is spent")
	expect(not (launcher.get_node("Model/LoadedRocket") as Node3D).visible, "with no rocket in the muzzle")
	expect(not launcher.server_fire(0.0, 0.0), "it can't fire again")
	expect_eq(rockets().size(), 1, "still one rocket")
	var instance_id := inventory.get_slot_instance_id(SLOT)
	expect(bool(inventory.get_slot_state(SLOT).get(RocketLauncher.SPENT_KEY, false)), "spent is saved with the item")
	if flying.size() == 1:
		var rocket := flying[0]
		expect_vec3_near(rocket.linear_velocity.normalized(), Vector3.FORWARD, 0.01, "it flies along the aim")
		expect_near(rocket.linear_velocity.length(), 70.0, 0.5, "at the rocket speed")
		expect_vec3_near(-rocket.global_basis.z.normalized(), Vector3.FORWARD, 0.01, "nose first")
		expect_eq(rocket.owner_peer_id, 1, "it belongs to the shooter")
	clear_rockets()
	await create_timer(RocketLauncher.SPENT_SECONDS * 0.5).timeout
	expect_eq(inventory.get_slot_item(SLOT), ITEM_ID, "halfway through, the launcher is still there")
	# Moved to another hotbar slot meanwhile: it is still found and removed.
	var stack := inventory.take_stack(SLOT)
	inventory.set_slot(3, stack.item_id, stack.count, stack.state, stack.instance_id)
	await create_timer(RocketLauncher.SPENT_SECONDS * 0.5 + 0.2).timeout
	expect_eq(inventory.find_instance(instance_id), -1, "the empty launcher is gone after the delay")
	expect_eq(inventory.count_item(ITEM_ID), 0, "nothing of it is left in the hotbar")


func test_flies_straight_and_explodes_on_impact() -> void:
	clear_rockets()
	var shooter := fresh_player(2, Vector3(30.0, 0.0, 40.0))
	var target := fresh_player(3, Vector3(30.0, 0.0, 28.0))
	var launcher := arm(shooter)
	expect(launcher != null and launcher.server_fire(0.0, 0.0), "fires at the player ahead")
	var flying := rockets()
	expect_eq(flying.size(), 1, "the rocket is out")
	var start_y := flying[0].global_position.y if flying.size() == 1 else 0.0
	await physics_frame
	await physics_frame
	await physics_frame
	if is_instance_valid(flying[0]) and not flying[0].is_queued_for_deletion():
		var rocket := flying[0]
		expect(rocket.global_position.y <= start_y, "gravity pulls it down a little")
		expect(start_y - rocket.global_position.y < 0.1, "but only a little: it flies almost straight")
		expect_vec3_near(-rocket.global_basis.z.normalized(), rocket.linear_velocity.normalized(), 0.01, "still nose first")
	for _frame in range(40):
		await physics_frame
		if rockets().is_empty():
			break
	await process_frame
	expect(rockets().is_empty(), "the rocket explodes when it hits the player")
	expect(int(target.get_node("State").get("status")) != ALIVE, "the blast kills the player it hit")
	expect_eq(int(shooter.get_node("State").get("status")), ALIVE, "the shooter, far away, is fine")
	var eliminations: Array = fixture.game_root.get("eliminations")
	expect(eliminations.has([2, 3]), "the kill goes to the shooter")
	clear_rockets()


func test_self_destructs() -> void:
	clear_rockets()
	var definition := load("res://resources/weapons/rpg7_rocket.tres") as GrenadeDefinition
	var rocket: Node = fixture.grenades.call("spawn_grenade", 9, Vector3(-40.0, 30.0, -40.0), Vector3.UP * 20.0, 0.05, definition, null)
	expect(rocket is Rocket, "the director spawns the rocket scene")
	for _frame in range(10):
		await physics_frame
	await process_frame
	expect(rockets().is_empty(), "a rocket that hits nothing blows up when its fuse runs out")


func test_trail() -> void:
	var trail := (load("res://scenes/effects/rocket_trail.tscn") as PackedScene).instantiate() as RocketTrail
	expect(trail != null, "the trail scene is a RocketTrail")
	if trail == null:
		return
	expect(not trail.local_coords, "its smoke stays where it was left in the world")
	var stand_in := Node3D.new()
	root.add_child(stand_in)
	stand_in.global_position = Vector3(5.0, 2.0, 5.0)
	root.add_child(trail)
	trail.follow(stand_in)
	expect_vec3_near(trail.global_position, Vector3(5.0, 2.0, 5.0 + trail.behind_distance), 0.01, "it sits at the rocket's tail")
	stand_in.queue_free()
	await process_frame
	expect(not trail.emitting, "it stops smoking when the rocket is gone")
	expect(is_instance_valid(trail) and not trail.is_queued_for_deletion(), "but its smoke lingers to fade out")
	await create_timer(trail.lifetime + 0.4).timeout
	expect(not is_instance_valid(trail), "and then the trail is cleaned up")


func test_sound_wiring() -> void:
	var definition := load("res://resources/weapons/rpg7_rocket.tres") as GrenadeDefinition
	expect(definition.explosion_sound != null, "the rocket has its impact sound")
	var rocket := definition.scene.instantiate()
	for sound_name in ["LaunchAudio", "FuseAudio"]:
		var player := rocket.get_node_or_null(sound_name) as AudioStreamPlayer3D
		expect(player != null and player.stream != null, "the rocket has %s" % sound_name)
	var whizz := (rocket.get_node("FuseAudio") as AudioStreamPlayer3D).stream as AudioStreamMP3
	expect(whizz != null and whizz.loop, "the whizz loops for the whole flight")
	rocket.free()
