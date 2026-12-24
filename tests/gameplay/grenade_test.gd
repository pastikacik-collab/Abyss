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
const GRENADE_SLOT := ItemContainer.QUICK_SLOT_BASE
const SMOKE_ITEM := "grenade_smoke"
const SMOKE_SLOT := ItemContainer.QUICK_SLOT_BASE + 1

var fixture: RefCounted


func run_tests() -> Variant:
	test_hotbar_stacks()
	test_fragment_directions()
	await setup_world()
	test_starting_grenades()
	await test_pin_throw_and_cancel()
	test_throw_force()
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
	test_switching_away_while_cooking_drops_it()
	await test_throw_charge_bar()
	test_sound_wiring()
	test_held_looks_like_thrown()
	fixture.dispose()
	return true


func test_hotbar_stacks() -> void:
	var hotbar: Node = (load("res://scripts/inventory/item_container.gd") as GDScript).new()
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
	expect_eq(hotbar_ui.get_slot_text("rifle_ar15", 1), "M4A4", "single items show just the name")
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
	# Item switch timing has its own test in equipment_test.gd; here switches are instant.
	(player.get_node("Equipment") as EquipmentController).switch_seconds = 0.0
	return player


## The grenade held from `slot` (created once that slot has been selected).
func thrower_of(player: Node, slot: int = GRENADE_SLOT) -> GrenadeThrower:
	var equipment: EquipmentController = player.get_node("Equipment")
	return equipment.get_equippable(slot) as GrenadeThrower


func grenades_left(player: Node, slot: int) -> int:
	return (player.get_node("Backpack") as SpatialContainer).count_item(ItemContainer.get_quick_item(slot))


func live_grenades() -> int:
	return int(fixture.grenades.call("get_live_grenade_count"))


func test_starting_grenades() -> void:
	var player := fresh_player(1, Vector3(0.0, 0.0, 0.0))
	var hotbar: Node = player.get_node("Inventory")
	expect_eq(ItemContainer.get_quick_item(GRENADE_SLOT), GRENADE_ITEM, "the first quick slot draws frags")
	expect_eq(grenades_left(player, GRENADE_SLOT), 2, "players spawn with 2 frags")
	hotbar.call("select_slot", GRENADE_SLOT)
	expect(not bool(player.get("weapon_equipped")), "selecting the grenade slot holsters the rifle")


func test_pin_throw_and_cancel() -> void:
	var player := fresh_player(1, Vector3(0.0, 0.0, 0.0))
	var hotbar: Node = player.get_node("Inventory")
	expect(thrower_of(player) == null, "with the rifle out, no grenade is in hand")

	# Equipping just puts the grenade in hand: the pin stays in until right click.
	hotbar.call("select_slot", GRENADE_SLOT)
	var thrower := thrower_of(player)
	expect(thrower != null and thrower.visible, "selecting the frag slot puts a frag in hand")
	expect(thrower.pulled_definition != null, "the frag is ready in hand")
	expect(not bool(thrower.get("pin_pulled")), "equipping a grenade leaves its pin in")
	expect(not bool(thrower.get("lever_released")), "the lever is still held after equipping")
	for _frame in range(5):
		await physics_frame
	expect_eq(int(player.get_node("State").get("status")), ALIVE, "a held grenade never goes off")
	expect_eq(grenades_left(player, GRENADE_SLOT), 2, "equipping doesn't use a grenade")

	# Winding up pulls the pin; switching away mid wind-up puts it back.
	expect(thrower.call("server_wind_up"), "right click winds up the throw")
	expect(bool(thrower.get("pin_pulled")), "winding up pulls the pin")
	hotbar.call("select_slot", 0)
	expect(not bool(thrower.get("pin_pulled")), "switching away puts the pin back")
	expect(not bool(thrower.get("winding")), "switching away cancels the wind-up")
	expect_eq(live_grenades(), 0, "a pin put back drops nothing")
	expect(not thrower.call("server_wind_up"), "you can't wind up a throw with the rifle selected")
	hotbar.call("select_slot", GRENADE_SLOT)
	expect(thrower_of(player) == thrower, "re-selecting the slot brings back the same grenade")
	expect(not bool(thrower.get("pin_pulled")), "re-equipped, the pin is in again")

	# The lever can only be let go while winding up.
	expect(not thrower.call("server_release_lever"), "the lever can't be let go without winding up")
	expect(not thrower.call("server_throw", 0.0, 0.3), "you can't throw without winding up")
	expect(thrower.call("server_wind_up"), "holding right click winds up the throw")
	expect(bool(thrower.get("pin_pulled")), "the pin is out while winding up")
	expect(not thrower.call("server_wind_up"), "winding up twice does nothing")

	# Releasing throws one live grenade with the full fuse (the lever flies off on release).
	expect(thrower.call("server_throw", 0.0, 0.3), "releasing right click throws")
	expect_eq(live_grenades(), 1, "a throw spawns one live grenade")
	expect_eq(grenades_left(player, GRENADE_SLOT), 1, "a throw uses one grenade")
	var thrown: Array = fixture.grenades.get_children().filter(func(n: Node) -> bool: return n is Grenade)
	if thrown.size() == 1:
		var definition: GrenadeDefinition = load("res://resources/weapons/frag_grenade.tres")
		expect_near((thrown[0] as Grenade).fuse_remaining, definition.fuse_time, 0.05,
			"an uncooked throw starts the full fuse as it leaves the hand")
	expect(not bool(thrower.get("pin_pulled")), "the next grenade comes up with its pin in")
	expect(thrower.pulled_definition != null, "the next grenade is ready in hand")
	expect(not thrower.call("server_wind_up"), "the throw cooldown blocks an instant second wind-up")

	# Requests that don't come from the owner are ignored (a direct call has sender 0).
	thrower.set("last_throw_msec", -100000)
	thrower.call("request_wind_up")
	expect(not bool(thrower.get("winding")), "a wind-up request from another peer is ignored")

	# Throw the last grenade: the slot empties and nothing is left in hand.
	thrower.call("server_wind_up")
	thrower.call("server_throw", 0.0, 0.3)
	expect_eq(grenades_left(player, GRENADE_SLOT), 0, "the last throw uses the last grenade")
	expect_eq(int(hotbar.get("selected_slot")), 0, "and the gun comes back out")
	expect(bool(player.get("weapon_equipped")), "in hand")
	expect(not (player.get_node("Equipment") as EquipmentController).can_select(GRENADE_SLOT), "with no frags left they can't be drawn")
	player.call("request_hotbar_slot", GRENADE_SLOT)
	expect_eq(int(hotbar.get("selected_slot")), 0, "and the server refuses to")
	expect_eq(live_grenades(), 2, "the last grenade is still thrown even though its slot empties")
	expect(thrower.pulled_definition == null, "with no grenades left, nothing is in hand")
	thrower.set("last_throw_msec", -100000)
	expect(not thrower.call("server_wind_up"), "an empty slot can't wind up")
	clear_grenades()


func test_throw_force() -> void:
	var definition: GrenadeDefinition = load("res://resources/weapons/frag_grenade.tres")
	var tap: float = GrenadeThrower.get_throw_speed(definition, 0.0)
	var half: float = GrenadeThrower.get_throw_speed(definition, 0.5)
	var full: float = GrenadeThrower.get_throw_speed(definition, 1.0)
	expect_near(tap, definition.throw_speed * definition.min_throw_fraction, 0.001, "a tap is a gentle lob")
	expect(tap < half and half < full, "holding longer throws harder")
	expect_near(full, definition.throw_speed, 0.001, "a full hold throws at full speed")
	expect_near(GrenadeThrower.get_throw_speed(definition, 5.0), full, 0.001, "holding past full charge adds nothing")

	# Playtest tuning: a full throw goes about twice as far as the old 14 m/s throw, and the
	# blast and its shrapnel are deadlier.
	var old_range := flat_throw_range(14.0, definition.throw_lift, 30.0)
	expect(flat_throw_range(full, definition.throw_lift, 30.0) >= old_range * 2.0, "a full throw goes at least twice as far as before")
	expect(definition.blast_radius >= 2.5, "the lethal blast radius is at least 2.5 m")
	expect(definition.fragment_count >= 120, "a frag throws at least 120 fragments")
	expect(definition.fragment_bullet.damage >= 60.0, "each fragment does at least 60 damage")

	clear_grenades()
	var player := fresh_player(15, Vector3(0.0, 0.0, -80.0))
	var hotbar: Node = player.get_node("Inventory")
	hotbar.call("select_slot", GRENADE_SLOT)
	var thrower := thrower_of(player, GRENADE_SLOT)
	thrower.set("last_throw_msec", -100000)
	thrower.call("server_wind_up")
	thrower.set("wind_start_msec", Time.get_ticks_msec() - int(definition.full_charge_time * 1000.0) - 50)
	expect_near(float(thrower.call("get_charge")), 1.0, 0.001, "a long hold is fully charged")
	thrower.call("server_throw", 0.0, 0.0)
	var thrown: Array = fixture.grenades.get_children().filter(func(n: Node) -> bool: return n is Grenade)
	if thrown.size() == 1:
		var speed := Vector2((thrown[0] as Grenade).linear_velocity.x, (thrown[0] as Grenade).linear_velocity.z).length()
		expect_near(speed, definition.throw_speed, 0.5, "a fully charged throw leaves at full speed")
	clear_grenades()


## Flat-ground range of a throw from hand height at `pitch_degrees`, ignoring drag.
static func flat_throw_range(speed: float, lift: float, pitch_degrees: float) -> float:
	var gravity := 9.8
	var forward := speed * cos(deg_to_rad(pitch_degrees))
	var up := speed * sin(deg_to_rad(pitch_degrees)) + lift
	var flight := (up + sqrt(up * up + 2.0 * gravity * GrenadeThrower.HAND_HEIGHT)) / gravity
	return forward * flight


func test_blast_radius() -> void:
	var player := fresh_player(2, Vector3(20.0, 0.0, 0.0))
	var health: Node = player.get_node("Health")
	var torso: Area3D = player.find_child("TorsoHitbox", true, false)
	var explosion: Node = fixture.explosion_service
	var torso_center: Vector3 = explosion.get_hitbox_center(torso)

	var far_center := point_at_hitbox_distance(torso, torso_center, 1.2)
	expect(explosion.call("apply_blast", far_center, 1.0, 9) == 0 or nearest_part_distance(player, far_center) <= 1.0,
		"a blast 1.2 m from the torso should not reach it")
	expect_eq(float(health.body_part_health["torso"]), float(health.get("torso_max_health")), "the torso 1.2 m away keeps its health")

	var near_center := point_at_hitbox_distance(torso, torso_center, 0.8)
	expect(int(explosion.call("apply_blast", near_center, 1.0, 9)) >= 1, "a blast 0.8 m from the torso hits it")
	# Destroying the torso is lethal, so they are dead at once.
	var state: PlayerState = player.get_node("State")
	expect(float(health.body_part_health["torso"]) == 0.0 or state.status == PlayerState.LifeStatus.ELIMINATED,
		"the player inside the blast dies")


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
	expect_eq(float(health.body_part_health["torso"]), float(health.get("torso_max_health")), "a wall between the blast and the torso protects it")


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
	var hotbar: Node = player.get_node("Inventory")
	hotbar.call("select_slot", GRENADE_SLOT)
	var thrower := thrower_of(player, GRENADE_SLOT)
	thrower.set("last_throw_msec", -100000)
	expect(thrower.call("server_wind_up"), "winding up for the cooking test")
	expect(thrower.call("server_release_lever"), "left click while winding lets the lever go")
	var definition: GrenadeDefinition = load("res://resources/weapons/frag_grenade.tres")
	expect_near(float(thrower.get("fuse_remaining")), definition.fuse_time, 0.001, "letting the lever go starts the fuse")
	expect(not thrower.call("server_release_lever"), "the lever can't be let go twice")
	thrower.set("fuse_remaining", 0.05)
	for _frame in range(10):
		await physics_frame
	expect(not bool(thrower.get("lever_released")), "the fuse ending clears the hand")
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
	var hotbar: Node = player.get_node("Inventory")
	expect_eq(ItemContainer.get_quick_item(SMOKE_SLOT), SMOKE_ITEM, "the second quick slot draws smokes")
	expect_eq(grenades_left(player, SMOKE_SLOT), 2, "players spawn with 2 smokes")
	hotbar.call("select_slot", SMOKE_SLOT)
	var thrower := thrower_of(player, SMOKE_SLOT)
	expect(thrower.item.id == SMOKE_ITEM, "the smoke slot holds a smoke grenade")
	thrower.set("last_throw_msec", -100000)
	var pulled: Resource = thrower.get("pulled_definition")
	expect(pulled == thrower.item.data, "the thrower knows a smoke is in hand")
	expect(thrower.call("server_wind_up"), "the smoke grenade can be wound up")
	expect(thrower.call("server_release_lever"), "the smoke's lever can be let go")
	expect_near(float(thrower.get("fuse_remaining")), float(pulled.get("fuse_time")), 0.001, "smoke uses its own fuse")
	expect(thrower.call("server_throw", 0.0, 0.3), "the smoke grenade can be thrown")
	expect_eq(grenades_left(player, SMOKE_SLOT), 1, "a smoke throw uses one smoke")
	expect_eq(grenades_left(player, GRENADE_SLOT), 2, "throwing smoke leaves the frags alone")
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
	expect_eq(float(health.body_part_health["torso"]), float(health.get("torso_max_health")), "smoke doesn't hurt anyone")
	expect_eq(int(player.get_node("State").get("status")), ALIVE, "smoke doesn't take anyone down")
	await create_timer(0.5).timeout
	expect_eq(live_grenades(), 0, "the smoke grenade is removed once its smoke time is up")


func test_smoke_cooked_in_hand_drops() -> void:
	clear_grenades()
	var player := fresh_player(13, Vector3(0.0, 0.0, 60.0))
	var hotbar: Node = player.get_node("Inventory")
	hotbar.call("select_slot", SMOKE_SLOT)
	var thrower := thrower_of(player, SMOKE_SLOT)
	thrower.set("last_throw_msec", -100000)
	thrower.call("server_wind_up")
	expect(thrower.call("server_release_lever"), "lever let go for the smoke cooking test")
	thrower.set("fuse_remaining", 0.05)
	for _frame in range(10):
		await physics_frame
	expect(not bool(thrower.get("lever_released")), "the smoke fuse ending clears the hand")
	expect_eq(int(player.get_node("State").get("status")), ALIVE, "cooking a smoke too long doesn't hurt you")
	expect_eq(live_grenades(), 1, "an over-cooked smoke drops and starts smoking")
	clear_grenades()


func test_switching_away_while_cooking_drops_it() -> void:
	clear_grenades()
	var player := fresh_player(14, Vector3(80.0, 0.0, 0.0))
	var hotbar: Node = player.get_node("Inventory")
	hotbar.call("select_slot", GRENADE_SLOT)
	var thrower := thrower_of(player, GRENADE_SLOT)
	thrower.set("last_throw_msec", -100000)
	thrower.call("server_wind_up")
	thrower.call("server_release_lever")
	hotbar.call("select_slot", 0)
	expect_eq(live_grenades(), 1, "switching away with the lever gone drops the live grenade")
	expect_eq(grenades_left(player, GRENADE_SLOT), 1, "the dropped grenade is used up")
	expect(not bool(thrower.get("lever_released")), "nothing is cooking in hand any more")

	# Switching away mid wind-up with the lever held just puts the pin back.
	hotbar.call("select_slot", GRENADE_SLOT)
	thrower.set("last_throw_msec", -100000)
	thrower.call("server_wind_up")
	hotbar.call("select_slot", 0)
	expect_eq(live_grenades(), 1, "switching away with the lever held drops nothing")
	expect_eq(grenades_left(player, GRENADE_SLOT), 1, "and keeps the grenade")
	expect(not bool(thrower.get("winding")), "the wind-up is cancelled")
	clear_grenades()


func test_throw_charge_bar() -> void:
	expect_eq(ThrowChargeBar.get_label_text(0.5, false), "THROW 50%", "the bar label shows the charge")
	expect_eq(ThrowChargeBar.get_label_text(1.0, true), "THROW 100%  |  COOKING", "the label warns when cooking")
	var bar: ThrowChargeBar = load("res://scenes/ui/throw_charge_bar.tscn").instantiate()
	root.add_child(bar)
	await process_frame
	expect(not bar.visible, "with no thrower bound the bar is hidden")
	var player := fresh_player(16, Vector3(-80.0, 0.0, 0.0))
	player.get_node("Inventory").call("select_slot", GRENADE_SLOT)
	var thrower: GrenadeThrower = thrower_of(player)
	bar.bind_thrower(thrower)
	await process_frame
	expect(not bar.visible, "the bar stays hidden until right click is held")
	thrower.last_throw_msec = -100000
	thrower.server_wind_up()
	thrower.wind_start_msec = Time.get_ticks_msec() - 500
	await process_frame
	expect(bar.visible, "winding up shows the bar")
	expect_near(bar.bar.value, 0.5, 0.05, "the bar fills with the hold time")
	expect(bar.fill_style.bg_color.is_equal_approx(bar.charging_color), "a partial charge uses the charging colour")
	thrower.wind_start_msec = Time.get_ticks_msec() - 2000
	await process_frame
	expect(bar.fill_style.bg_color.is_equal_approx(bar.full_color), "a full charge turns the bar green")
	thrower.server_release_lever()
	await process_frame
	expect(bar.fill_style.bg_color.is_equal_approx(bar.cooking_color), "letting the lever go turns the bar red")
	thrower.server_throw(0.0, 0.3)
	await process_frame
	expect(not bar.visible, "the bar hides after the throw")
	bar.queue_free()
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


## The grenade in hand is the one that flies, at the same size: the hand mount scales what it holds.
func test_held_looks_like_thrown() -> void:
	var player_scene: Node = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	var mount := player_scene.get_node("View/Hands/HandMount") as Node3D
	for kind: String in ["frag", "smoke"]:
		var held: Node3D = (load("res://scenes/items/%s_grenade_held.tscn" % kind) as PackedScene).instantiate()
		var thrown: Node3D = (load("res://scenes/weapons/%s_grenade.tscn" % kind) as PackedScene).instantiate()
		var held_body := held.get_node("Body") as Node3D
		var thrown_body := thrown.get_node("Body") as Node3D
		expect_eq(held_body.scene_file_path, thrown_body.scene_file_path, "the held %s grenade is the thrown one's model" % kind)
		var held_scale := (mount.transform * held.transform * held_body.transform).basis.get_scale()
		expect_vec3_near(held_scale, thrown_body.scale, 0.01, "at the same size")
		held.free()
		thrown.free()
	player_scene.free()


## The grenade sounds live as AudioStreamPlayer3D nodes in the scenes, each with its own file.
func test_sound_wiring() -> void:
	var expected := {
		"res://scenes/items/frag_grenade_held.tscn": {"EquipAudio": "granade_equip", "PinAudio": "granade_pin"},
		"res://scenes/items/smoke_grenade_held.tscn": {"EquipAudio": "granade_equip", "PinAudio": "granade_pin"},
		"res://scenes/weapons/frag_grenade.tscn": {"FuseAudio": "granade_throw_fuse", "ImpactAudio": "granade_impact"},
		"res://scenes/weapons/smoke_grenade.tscn": {"ImpactAudio": "granade_impact", "SmokeAudio": "granade_smoke_sound"},
		"res://scenes/effects/explosion.tscn": {"ExplosionAudio": "granade_explode_f1"},
	}
	for scene_path: String in expected:
		var root: Node = (load(scene_path) as PackedScene).instantiate()
		var sounds: Dictionary = expected[scene_path]
		for node_name: String in sounds:
			var player := root.get_node_or_null(node_name) as AudioStreamPlayer3D
			var file := "res://audio/granades/%s.mp3" % sounds[node_name]
			expect(player != null and player.stream != null and player.stream.resource_path == file,
				"%s has %s playing %s" % [scene_path.get_file(), node_name, file.get_file()])
			if player != null:
				expect(not player.autoplay, "%s in %s waits to be played by code" % [node_name, scene_path.get_file()])
		root.free()
	# The smoke grenade has no fuse hiss; the frag makes no smoke sound.
	var smoke: Node = (load("res://scenes/weapons/smoke_grenade.tscn") as PackedScene).instantiate()
	expect(smoke.get_node_or_null("FuseAudio") == null, "a smoke grenade has no fuse sound")
	smoke.free()
	# The explosion effect lives until its sound has finished.
	var explosion: OneShotEffect = (load("res://scenes/effects/explosion.tscn") as PackedScene).instantiate()
	var explosion_sound: AudioStream = (explosion.get_node("ExplosionAudio") as AudioStreamPlayer3D).stream
	expect(explosion.get_duration() >= explosion_sound.get_length(), "the explosion effect outlives its sound")
	explosion.free()
	# Harder bounces are louder.
	expect_near(Grenade.get_impact_volume_offset(Grenade.IMPACT_MIN_SPEED), Grenade.IMPACT_QUIET_DB, 0.01,
		"the softest bounce plays quietest")
	expect_near(Grenade.get_impact_volume_offset(20.0), 0.0, 0.01, "a hard bounce plays at full volume")
	expect(Grenade.get_impact_volume_offset(3.0) < Grenade.get_impact_volume_offset(6.0), "louder the harder it lands")
	expect(Grenade.new().has_method("_on_body_shape_entered"), "bounces are heard from shape contacts, so node-less ground like Terrain3D counts")
