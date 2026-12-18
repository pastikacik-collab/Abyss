extends "res://tests/test_case.gd"
## Grenades: hotbar stacks, pin/throw/cancel authority, blast radius, shrapnel, kill credit.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(_peer_id: int) -> String:
	return "Tester"
"""
const ALIVE := 0
const GRENADE_ITEM := "grenade_frag"
const GRENADE_SLOT := 1
const SMOKE_ITEM := "grenade_smoke"
const SMOKE_SLOT := 2

var fixture: RefCounted


func run_tests() -> Variant:
	test_hotbar_stacks()
	test_fragment_directions()
	await setup_world()
	test_starting_grenades()
	test_pin_throw_and_cancel()
	test_blast_radius()
	await test_blast_blocked_by_wall()
	test_fragment_burst()
	await test_one_kill_per_death()
	test_self_kill()
	await test_cooking_explodes_in_hand()
	await test_thrown_grenade_explodes()
	test_smoke_throw()
	await test_smoke_grenade_lingers()
	await test_smoke_cooked_in_hand_drops()
	await test_pinned_throw_is_a_dud()
	fixture.dispose()
	return true


func test_hotbar_stacks() -> void:
	var hotbar: Node = (load("res://scripts/inventory/hotbar_component.gd") as GDScript).new()
	expect(hotbar.call("set_slot", 1, GRENADE_ITEM, 2), "a stack should fit in a slot")
	expect_eq(hotbar.call("get_slot_count", 1), 2, "slot count should be stored")
	expect(not hotbar.call("set_slot", 1, GRENADE_ITEM, 2), "setting the same stack again is not a change")
	expect(hotbar.call("consume_from_slot", 1), "consuming from a stack should work")
	expect_eq(hotbar.call("get_slot_count", 1), 1, "one grenade should be left")
	expect(hotbar.call("consume_from_slot", 1), "consuming the last grenade should work")
	expect_eq(hotbar.call("get_slot_item", 1), "", "an empty stack should clear the slot")
	expect(not hotbar.call("consume_from_slot", 1), "an empty slot has nothing to consume")
	expect_eq(hotbar.call("get_slot_count", 0), 0, "empty slots count 0")
	var hotbar_ui: GDScript = load("res://scripts/ui/hotbar.gd")
	expect_eq(hotbar_ui.get_slot_text(GRENADE_ITEM, 2), "Frag x2", "stackable items show their count")
	expect_eq(hotbar_ui.get_slot_text("rifle_ar15", 1), "AR-15", "single items show just the name")
	hotbar.free()


func test_fragment_directions() -> void:
	var service: GDScript = load("res://scripts/weapons/projectile_service.gd")
	var first: Array[Vector3] = service.generate_fragment_directions(1234, 40)
	var again: Array[Vector3] = service.generate_fragment_directions(1234, 40)
	var other: Array[Vector3] = service.generate_fragment_directions(4321, 40)
	expect_eq(first.size(), 40, "one direction per fragment")
	expect(first == again, "the same seed should give the same directions on every peer")
	expect(first != other, "a different seed should give different directions")
	var all_valid := true
	for direction in first:
		if absf(direction.length() - 1.0) > 0.001 or direction.y < -0.16:
			all_valid = false
	expect(all_valid, "directions should be unit length and mostly level or upward")


func setup_world() -> void:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	await physics_frame


## Spawns (or respawns) a fresh player for `peer_id`, standing at `spot`.
func fresh_player(peer_id: int, spot: Vector3) -> CharacterBody3D:
	var registry: Node3D = fixture.players
	if registry.get_player(peer_id) != null:
		registry.call("remove_player", peer_id)
	registry.respawn_peers([peer_id] as Array[int])
	var player: CharacterBody3D = registry.get_player(peer_id)
	player.global_position = spot
	return player


func thrower_of(player: Node) -> Node:
	return player.get_node("GrenadeThrower")


func live_grenades() -> int:
	return int(fixture.grenades.call("get_live_grenade_count"))


func test_starting_grenades() -> void:
	var player := fresh_player(1, Vector3(0.0, 0.0, 0.0))
	var hotbar: Node = player.get_node("Hotbar")
	expect_eq(hotbar.call("get_slot_item", GRENADE_SLOT), GRENADE_ITEM, "players spawn with frags in slot 2")
	expect_eq(hotbar.call("get_slot_count", GRENADE_SLOT), 2, "players spawn with 2 frags")
	hotbar.call("select_slot", GRENADE_SLOT)
	expect(not bool(player.get("weapon_equipped")), "selecting the grenade slot holsters the rifle")


func test_pin_throw_and_cancel() -> void:
	var player := fresh_player(1, Vector3(0.0, 0.0, 0.0))
	var hotbar: Node = player.get_node("Hotbar")
	var thrower := thrower_of(player)
	expect(not thrower.call("server_pull_pin"), "the pin can't be pulled with the rifle selected")
	hotbar.call("select_slot", GRENADE_SLOT)

	# Cancel keeps the grenade.
	expect(thrower.call("server_pull_pin"), "pulling the pin should work with the grenade selected")
	expect(not thrower.call("server_pull_pin"), "the pin can't be pulled twice")
	thrower.call("server_cancel")
	expect(not bool(thrower.get("pin_pulled")), "cancel puts the pin back")
	expect_eq(hotbar.call("get_slot_count", GRENADE_SLOT), 2, "cancelling doesn't use a grenade")

	# Throw spawns one grenade and uses one.
	thrower.call("server_pull_pin")
	expect(thrower.call("server_throw", 0.0, 0.3), "throwing with the pin out should work")
	expect_eq(live_grenades(), 1, "a throw spawns one live grenade")
	expect_eq(hotbar.call("get_slot_count", GRENADE_SLOT), 1, "a throw uses one grenade")
	expect(not thrower.call("server_throw", 0.0, 0.3), "the throw cooldown blocks an instant second throw")
	expect(not thrower.call("server_pull_pin"), "the throw cooldown blocks an instant second pull")

	# Requests that don't come from the owner are ignored (a direct call has sender 0).
	thrower.set("last_throw_msec", -100000)
	thrower.call("request_pull_pin")
	expect(not bool(thrower.get("pin_pulled")), "a pin request from another peer is ignored")

	# Throw the last grenade: the slot empties and the pin can't be pulled.
	thrower.call("server_pull_pin")
	thrower.call("server_throw", 0.0, 0.3)
	expect_eq(hotbar.call("get_slot_item", GRENADE_SLOT), "", "the last throw empties the slot")
	thrower.set("last_throw_msec", -100000)
	expect(not thrower.call("server_pull_pin"), "an empty slot can't be pulled")
	clear_grenades()


func test_blast_radius() -> void:
	var player := fresh_player(2, Vector3(20.0, 0.0, 0.0))
	var health: Node = player.get_node("Health")
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	var explosion: Node = fixture.explosion_service
	var torso_center: Vector3 = explosion.get_hitbox_center(torso)

	var far_center := point_at_hitbox_distance(torso, torso_center, 1.2)
	expect(explosion.call("apply_blast", far_center, 1.0, 9) == 0 or nearest_part_distance(player, far_center) <= 1.0,
		"a blast 1.2 m from the torso should not reach it")
	expect_eq(float(health.body_part_health["torso"]), 100.0, "the torso 1.2 m away keeps its health")

	var near_center := point_at_hitbox_distance(torso, torso_center, 0.8)
	expect(int(explosion.call("apply_blast", near_center, 1.0, 9)) >= 1, "a blast 0.8 m from the torso hits it")
	expect_eq(float(health.body_part_health["torso"]), 0.0, "the torso inside the blast drops to 0")


func test_blast_blocked_by_wall() -> void:
	var player := fresh_player(3, Vector3(-20.0, 0.0, 0.0))
	var health: Node = player.get_node("Health")
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	var explosion: Node = fixture.explosion_service
	var torso_center: Vector3 = explosion.get_hitbox_center(torso)
	var center := point_at_hitbox_distance(torso, torso_center, 0.6)
	var wall_x := (center.x + torso_center.x) * 0.5
	fixture.add_wall(Vector3(wall_x, torso_center.y, torso_center.z), Vector3(0.05, 4.0, 4.0))
	await physics_frame
	await physics_frame
	explosion.call("apply_blast", center, 1.0, 9)
	expect_eq(float(health.body_part_health["torso"]), 100.0, "a wall between the blast and the torso protects it")


func test_fragment_burst() -> void:
	var projectiles: Node = fixture.projectile_service
	var before: int = projectiles.get("active_projectiles").size()
	var shrapnel: Resource = load("res://resources/weapons/shrapnel.tres")
	var ids: Array[int] = projectiles.call("spawn_fragment_burst", 9, shrapnel, Vector3(0.0, 30.0, 0.0), 40, 77)
	expect_eq(ids.size(), 40, "a burst creates one projectile per fragment")
	expect_eq(projectiles.get("active_projectiles").size() - before, 40, "fragments are simulated on the server")
	for projectile_id in ids:
		projectiles.call("remove_projectile", projectile_id)


func test_one_kill_per_death() -> void:
	var player := fresh_player(4, Vector3(0.0, 0.0, 30.0))
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	var center: Vector3 = fixture.explosion_service.get_hitbox_center(torso)
	var definition: Resource = load("res://resources/weapons/frag_grenade.tres")
	var before: int = fixture.game_root.get("eliminations").size()
	fixture.explosion_service.call("explode", center, definition, 9)
	expect(int(player.get_node("State").get("status")) != ALIVE, "a grenade at the torso takes the player down")
	for _frame in range(20):
		await physics_frame
	var eliminations: Array = fixture.game_root.get("eliminations")
	expect_eq(eliminations.size() - before, 1, "blast plus shrapnel counts exactly one death")
	if eliminations.size() > before:
		expect_eq(eliminations[eliminations.size() - 1], [9, 4], "the thrower gets the kill")


func test_self_kill() -> void:
	var player := fresh_player(5, Vector3(0.0, 0.0, -30.0))
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	var center: Vector3 = fixture.explosion_service.get_hitbox_center(torso)
	var definition: Resource = load("res://resources/weapons/frag_grenade.tres")
	var before: int = fixture.game_root.get("eliminations").size()
	fixture.explosion_service.call("explode", center, definition, 5)
	var eliminations: Array = fixture.game_root.get("eliminations")
	expect_eq(eliminations.size() - before, 1, "your own grenade can kill you")
	if eliminations.size() > before:
		expect_eq(eliminations[eliminations.size() - 1], [5, 5], "a self-kill names you as the killer")


func test_cooking_explodes_in_hand() -> void:
	# A remote peer: the server's own local player (peer 1) would read the real mouse and throw.
	var player := fresh_player(7, Vector3(40.0, 0.0, 40.0))
	var hotbar: Node = player.get_node("Hotbar")
	var thrower := thrower_of(player)
	hotbar.call("select_slot", GRENADE_SLOT)
	thrower.set("last_throw_msec", -100000)
	expect(thrower.call("server_pull_pin"), "pin pulled for the cooking test")
	thrower.set("fuse_remaining", 0.05)
	for _frame in range(10):
		await physics_frame
	expect(not bool(thrower.get("pin_pulled")), "the fuse ending clears the pin")
	expect(int(player.get_node("State").get("status")) != ALIVE, "holding past the fuse blows up in your hand")


func test_thrown_grenade_explodes() -> void:
	clear_grenades()
	var player := fresh_player(6, Vector3(-40.0, 0.0, -40.0))
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	var center: Vector3 = fixture.explosion_service.get_hitbox_center(torso)
	var definition: Resource = load("res://resources/weapons/frag_grenade.tres")
	var grenade: Node = fixture.grenades.call("spawn_grenade", 9, center, Vector3.ZERO, 0.05, definition, null)
	expect(grenade != null, "the director spawns a live grenade")
	for _frame in range(12):
		await physics_frame
	expect_eq(live_grenades(), 0, "the grenade is removed when it explodes")
	expect(int(player.get_node("State").get("status")) != ALIVE, "the thrown grenade's blast hits the player")


func test_smoke_throw() -> void:
	clear_grenades()
	var player := fresh_player(11, Vector3(60.0, 0.0, 0.0))
	var hotbar: Node = player.get_node("Hotbar")
	var thrower := thrower_of(player)
	expect_eq(hotbar.call("get_slot_item", SMOKE_SLOT), SMOKE_ITEM, "players spawn with smoke in slot 3")
	expect_eq(hotbar.call("get_slot_count", SMOKE_SLOT), 2, "players spawn with 2 smokes")
	hotbar.call("select_slot", SMOKE_SLOT)
	thrower.set("last_throw_msec", -100000)
	expect(thrower.call("server_pull_pin"), "the smoke grenade's pin can be pulled")
	var pulled: Resource = thrower.get("pulled_definition")
	expect(pulled != null and str(pulled.get("item_id")) == SMOKE_ITEM, "the thrower knows a smoke is in hand")
	expect_near(float(thrower.get("fuse_remaining")), float(pulled.get("fuse_time")), 0.001, "smoke uses its own fuse")
	expect(thrower.call("server_throw", 0.0, 0.3), "the smoke grenade can be thrown")
	expect_eq(hotbar.call("get_slot_count", SMOKE_SLOT), 1, "a smoke throw uses one smoke")
	expect_eq(hotbar.call("get_slot_count", GRENADE_SLOT), 2, "throwing smoke leaves the frags alone")
	var thrown: Array = fixture.grenades.get_children().filter(func(n: Node) -> bool: return n is Grenade)
	expect_eq(thrown.size(), 1, "one smoke grenade is in the world")
	if thrown.size() == 1:
		var grenade: Grenade = thrown[0]
		expect(grenade.is_smoke(), "the thrown grenade is a smoke grenade")
		expect(grenade.get_node("CollisionShape3D").shape is CylinderShape3D, "the smoke grenade is a cylinder")
	clear_grenades()


func test_smoke_grenade_lingers() -> void:
	clear_grenades()
	var player := fresh_player(12, Vector3(-60.0, 0.0, 0.0))
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	var center: Vector3 = fixture.explosion_service.get_hitbox_center(torso)
	var definition: GrenadeDefinition = (load("res://resources/weapons/smoke_grenade.tres") as GrenadeDefinition).duplicate()
	definition.smoke_duration = 0.3
	var grenade: Grenade = fixture.grenades.call("spawn_grenade", 9, center, Vector3.ZERO, 0.05, definition, null)
	expect(grenade != null, "the director spawns a smoke grenade")
	for _frame in range(10):
		await physics_frame
	expect(is_instance_valid(grenade) and grenade.exploded, "the smoke grenade pops when its fuse ends")
	expect_eq(live_grenades(), 1, "the smoke grenade stays in the world while it smokes")
	var health: Node = player.get_node("Health")
	expect_eq(float(health.body_part_health["torso"]), 100.0, "smoke doesn't hurt anyone")
	expect_eq(int(player.get_node("State").get("status")), ALIVE, "smoke doesn't take anyone down")
	await create_timer(0.5).timeout
	expect_eq(live_grenades(), 0, "the smoke grenade is removed once its smoke time is up")


func test_smoke_cooked_in_hand_drops() -> void:
	clear_grenades()
	var player := fresh_player(13, Vector3(0.0, 0.0, 60.0))
	var hotbar: Node = player.get_node("Hotbar")
	var thrower := thrower_of(player)
	hotbar.call("select_slot", SMOKE_SLOT)
	thrower.set("last_throw_msec", -100000)
	expect(thrower.call("server_pull_pin"), "pin pulled for the smoke cooking test")
	thrower.set("fuse_remaining", 0.05)
	for _frame in range(10):
		await physics_frame
	expect(not bool(thrower.get("pin_pulled")), "the smoke fuse ending clears the pin")
	expect_eq(int(player.get_node("State").get("status")), ALIVE, "cooking a smoke too long doesn't hurt you")
	expect_eq(live_grenades(), 1, "an over-cooked smoke drops and starts smoking")
	clear_grenades()


func test_pinned_throw_is_a_dud() -> void:
	clear_grenades()
	var player := fresh_player(14, Vector3(80.0, 0.0, 0.0))
	var hotbar: Node = player.get_node("Hotbar")
	var thrower := thrower_of(player)
	hotbar.call("select_slot", GRENADE_SLOT)
	thrower.set("last_throw_msec", -100000)
	expect(thrower.call("server_throw", 0.0, -0.6), "a grenade can be thrown with the pin still in")
	expect_eq(hotbar.call("get_slot_count", GRENADE_SLOT), 1, "a pinned throw still uses up the grenade")
	var thrown: Array = fixture.grenades.get_children().filter(func(n: Node) -> bool: return n is Grenade)
	expect_eq(thrown.size(), 1, "the dud lands in the world")
	if thrown.size() != 1:
		return
	var dud: Grenade = thrown[0]
	expect(not dud.armed, "a grenade thrown with the pin in is not armed")
	dud.fuse_remaining = 0.05
	for _frame in range(15):
		await physics_frame
	expect(is_instance_valid(dud) and not dud.exploded, "a dud never goes off, even past its fuse")
	expect_eq(int(player.get_node("State").get("status")), ALIVE, "a dud at your feet doesn't hurt you")
	dud.explode()
	expect(not dud.exploded, "a dud can't be made to explode")
	dud.dud_remaining = 0.05
	for _frame in range(10):
		await physics_frame
	expect_eq(live_grenades(), 0, "duds are cleaned up after a while")

	# Same for smoke: thrown with the pin in, it never pops.
	hotbar.call("select_slot", SMOKE_SLOT)
	thrower.set("last_throw_msec", -100000)
	expect(thrower.call("server_throw", 0.0, -0.6), "a smoke can be thrown with the pin in")
	var smokes: Array = fixture.grenades.get_children().filter(func(n: Node) -> bool: return n is Grenade)
	if smokes.size() == 1:
		var smoke_dud: Grenade = smokes[0]
		smoke_dud.fuse_remaining = 0.05
		for _frame in range(10):
			await physics_frame
		expect(is_instance_valid(smoke_dud) and not smoke_dud.exploded, "a pinned smoke never pops")
	clear_grenades()


func clear_grenades() -> void:
	for child in fixture.grenades.get_children():
		if child is RigidBody3D:
			child.free()


## A point straight out along +X whose distance to the hitbox's surface is `distance`.
func point_at_hitbox_distance(hitbox: Area3D, hitbox_center: Vector3, distance: float) -> Vector3:
	var explosion: Node = fixture.explosion_service
	var surface_gap: float = explosion.distance_to_hitbox(hitbox_center + Vector3(10.0, 0.0, 0.0), hitbox)
	var extent := 10.0 - surface_gap
	return hitbox_center + Vector3(extent + distance, 0.0, 0.0)


func nearest_part_distance(player: Node, point: Vector3) -> float:
	var nearest := INF
	for node in player.find_children("*", "Area3D", true, false):
		var hitbox := node as Area3D
		if hitbox.is_in_group("player_hitboxes"):
			nearest = minf(nearest, fixture.explosion_service.distance_to_hitbox(point, hitbox))
	return nearest
