extends "res://tests/test_case.gd"
## Firearms: the shared mechanism (cadence, burst, manual action, magazine and single-round feeds,
## timed reloads), pellets and spread, and guns whose rounds live in the inventory.

var fixture: RefCounted
var next_peer := 40


func run_tests() -> Variant:
	use_server_peer()
	test_magazine_rifle_mechanism()
	test_client_shot_jitter()
	test_pump_shotgun_mechanism()
	test_bolt_action_mechanism()
	test_state_round_trips()
	test_shot_directions()
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	await physics_frame
	await test_shotgun_fires_pellets()
	await test_burst_fire()
	await test_timed_reload_from_inventory()
	await test_switching_cancels_reload()
	await test_looted_ammo_reloads()
	await test_dropped_gun_keeps_rounds()
	await test_respawn_refills_gun()
	await test_aimed_shots_follow_the_sights()
	await test_ak74m_item()
	fixture.dispose()
	return true


# --- Definitions, built as resources only --------------------------------------------------------

func make_rifle() -> WeaponDefinition:
	var definition := WeaponDefinition.new()
	definition.fire_rate_rpm = 600.0
	definition.fire_mode = WeaponDefinition.FireMode.AUTOMATIC
	definition.magazine_capacity = 3
	definition.reload_time = 2.0
	definition.bullet = BulletDefinition.new()
	return definition


func make_pump_shotgun() -> WeaponDefinition:
	var definition := WeaponDefinition.new()
	definition.fire_rate_rpm = 300.0
	definition.action = WeaponDefinition.Action.MANUAL
	definition.cycle_time = 0.6
	definition.feed = WeaponDefinition.Feed.INTERNAL
	definition.magazine_capacity = 5
	definition.per_round_reload_time = 0.5
	definition.projectiles_per_shot = 8
	definition.spread_degrees = 4.0
	definition.ads_spread_degrees = 3.0
	definition.ammo_item_id = "ammo_556"
	definition.bullet = BulletDefinition.new()
	return definition


func make_bolt_action() -> WeaponDefinition:
	var definition := WeaponDefinition.new()
	definition.fire_rate_rpm = 600.0
	definition.action = WeaponDefinition.Action.MANUAL
	definition.cycle_time = 1.2
	definition.magazine_capacity = 5
	definition.reload_time = 2.5
	definition.ads_fov = 30.0
	definition.bullet = BulletDefinition.new()
	return definition


## A stand-in for the inventory: hands out up to `pool` rounds and counts what it was asked for.
class AmmoPool:
	var pool: int = 0
	var requests: Array[int] = []

	func _init(rounds: int) -> void:
		pool = rounds

	func take(count: int) -> int:
		requests.append(count)
		var taken := mini(count, pool)
		pool -= taken
		return taken


# --- Mechanism ---------------------------------------------------------------------------------

func test_magazine_rifle_mechanism() -> void:
	var gun := FirearmMechanism.new(make_rifle())
	gun.fill()
	expect_eq(gun.get_round_count(), 3, "a new gun is full: one chambered, the rest in the magazine")
	expect_eq(gun.chamber, FirearmMechanism.DEFAULT_ROUND, "a gun without an ammo item uses placeholder rounds")

	expect(not gun.fire(1000).is_empty(), "the first shot fires")
	expect(gun.fire(1050).is_empty(), "600 rpm allows one shot per 100 ms")
	expect(not gun.fire(1100).is_empty(), "the next shot fires on the cadence boundary")
	expect_eq(gun.get_round_count(), 1, "each shot uses one round and chambers the next")

	var pool := AmmoPool.new(10)
	expect(gun.start_reload(1150, pool.pool), "a reload starts with ammo in the inventory")
	expect(gun.is_reloading(), "the gun is reloading")
	expect(not gun.can_fire(1300), "a magazine change can't be interrupted by firing")
	expect(not gun.start_reload(1200, pool.pool), "a second reload can't start during one")
	expect(not gun.update(3149, pool.take), "nothing happens before reload_time has passed")
	expect_eq(gun.get_magazine_count(), 0, "the rounds aren't in yet")
	expect(gun.update(3150, pool.take), "the reload finishes after reload_time")
	expect_eq(pool.requests, [3] as Array[int], "the magazine asks for exactly what it's missing")
	expect_eq(gun.get_round_count(), 4, "chamber + a full magazine")
	expect_eq(pool.pool, 7, "the rounds came out of the inventory")
	expect(not gun.can_reload(pool.pool), "a full magazine needs no reload")

	gun.fire(4000)
	expect(gun.start_reload(4100, pool.pool), "a reload starts")
	expect(gun.cancel_reload(), "a reload can be cancelled")
	expect(not gun.update(9000, pool.take), "a cancelled reload never completes")
	expect_eq(pool.pool, 7, "a cancelled magazine change uses no ammo")
	expect(not gun.start_reload(9100, 0), "no ammo, no reload")

	# Shooting dry with the cadence clear.
	gun.fire(10000)
	gun.fire(10200)
	gun.fire(10400)
	expect(gun.fire(10600).is_empty(), "an empty gun doesn't fire")
	expect(gun.start_reload(10700, pool.pool), "an empty gun reloads")
	gun.update(12700, pool.take)
	expect_eq(gun.chamber, FirearmMechanism.DEFAULT_ROUND, "reloading an empty gun chambers a round")
	expect_eq(gun.get_round_count(), 3, "an empty gun reloads to 3 rounds: 1 chambered, 2 in the magazine")


## The server forgives a client's shot arriving a little early, without raising the fire rate.
func test_client_shot_jitter() -> void:
	var definition := make_rifle()
	definition.magazine_capacity = 30
	var gun := FirearmMechanism.new(definition)
	gun.fill()
	var tolerance := Firearm.get_client_shot_tolerance_msec(definition)
	expect_eq(tolerance, 40, "600 rpm forgives 40 ms of jitter")
	expect(not gun.fire(1000, tolerance).is_empty(), "the first shot fires")
	expect(not gun.fire(1095, tolerance).is_empty(), "a shot 5 ms early still fires")
	expect_eq(gun.last_shot_msec, 1100, "and is booked when it was due")
	expect(gun.fire(1150, tolerance).is_empty(), "a shot far too early is refused")
	expect(not gun.fire(1170, tolerance).is_empty(), "jitter within the tolerance is fine")
	expect(gun.fire(1200, tolerance).is_empty(), "but early shots can't add up to a faster rate")
	expect(not gun.fire(1260, tolerance).is_empty(), "the next due shot fires")
	var shots := 0
	for now in range(1300, 2300, 10):
		if not gun.fire(now, tolerance).is_empty():
			shots += 1
	expect(shots <= 11, "spamming shots stays at the fire rate over a second (got %d)" % shots)
	expect_eq(Firearm.get_client_shot_tolerance_msec(make_fast_rifle()), 25, "a 1200 rpm gun forgives at most half its interval")


func make_fast_rifle() -> WeaponDefinition:
	var definition := make_rifle()
	definition.fire_rate_rpm = 1200.0
	return definition


func test_pump_shotgun_mechanism() -> void:
	var gun := FirearmMechanism.new(make_pump_shotgun())
	gun.fill()
	expect_eq(gun.chamber, "ammo_556", "rounds are the gun's ammo item")
	expect_eq(gun.get_round_count(), 5, "a new pump has 5 rounds")

	expect(not gun.fire(0).is_empty(), "the pump fires")
	expect(gun.chamber.is_empty(), "a manual action leaves the chamber empty after a shot")
	expect_eq(gun.phase, FirearmMechanism.Phase.CYCLING, "the action is being worked")
	expect(not gun.can_fire(300), "no shot while cycling, even past the fire-rate cadence")
	var pool := AmmoPool.new(2)
	expect(not gun.update(599, pool.take), "cycling takes cycle_time")
	expect(gun.update(600, pool.take), "cycling finishes")
	expect(not gun.chamber.is_empty() and gun.phase == FirearmMechanism.Phase.IDLE, "cycling chambers the next shell")
	expect(pool.requests.is_empty(), "cycling doesn't touch the inventory")
	gun.fire(600)
	gun.update(1200, pool.take)
	expect_eq(gun.get_magazine_count(), 2, "two shells left in the tube after two shots")

	# Shell-by-shell reload.
	expect(gun.start_reload(1300, pool.pool), "a shell reload starts")
	expect(not gun.update(1799, pool.take), "each shell takes per_round_reload_time")
	expect(gun.update(1800, pool.take), "the first shell goes in")
	expect_eq(gun.get_magazine_count(), 3, "one shell loaded")
	expect(gun.is_reloading(), "it keeps loading while there's room and ammo")
	gun.update(2300, pool.take)
	expect_eq(gun.get_magazine_count(), 4, "the second shell goes in")
	gun.update(2800, pool.take)
	expect(not gun.is_reloading(), "the reload stops when the inventory runs out")
	expect_eq(gun.get_magazine_count(), 4, "no shell came from an empty inventory")

	# Firing interrupts a shell reload.
	pool.pool = 10
	expect(gun.start_reload(3000, pool.pool), "another shell reload starts")
	expect(gun.can_fire(3100), "a shell reload can be interrupted")
	expect(not gun.fire(3100).is_empty(), "firing interrupts the reload")
	expect_eq(gun.phase, FirearmMechanism.Phase.CYCLING, "and the pump cycles as usual")
	gun.update(3700, pool.take)
	expect_eq(pool.pool, 10, "the interrupted reload loaded nothing more")

	# A reload stops at capacity.
	gun.start_reload(4000, pool.pool)
	for step in range(10):
		gun.update(4500 + step * 500, pool.take)
	expect_eq(gun.get_magazine_count(), 5, "the tube fills to capacity")
	expect(not gun.is_reloading(), "and the reload stops there")


func test_bolt_action_mechanism() -> void:
	var gun := FirearmMechanism.new(make_bolt_action())
	gun.fill()
	var pool := AmmoPool.new(10)
	expect(not gun.fire(0).is_empty(), "the bolt-action fires")
	expect(not gun.can_fire(1000), "the bolt must be worked first")
	expect(not gun.start_reload(1000, pool.pool), "no reload while the bolt is being worked")
	gun.update(1200, pool.take)
	expect(gun.can_fire(1200), "the bolt chambers the next round after cycle_time")
	gun.fire(1200)
	gun.update(2400, pool.take)
	expect(gun.start_reload(2500, pool.pool), "a magazine reload starts once cycled")
	gun.update(5000, pool.take)
	expect_eq(pool.requests, [3] as Array[int], "it tops up what the two shots and chambering took from the magazine")
	expect_eq(gun.get_round_count(), 6, "chamber + 5 in the magazine")


func test_state_round_trips() -> void:
	var gun := FirearmMechanism.new(make_rifle())
	gun.fill()
	gun.fire(1000)
	var saved := gun.to_item_state()
	var restored := FirearmMechanism.new(make_rifle())
	restored.load_item_state(saved)
	expect_eq(restored.get_round_count(), gun.get_round_count(), "item state keeps the rounds")
	expect_eq(restored.chamber, gun.chamber, "item state keeps the chamber")
	(saved["magazine"] as Array).clear()
	expect_eq(gun.get_magazine_count(), 1, "the saved state is a copy")

	gun.start_reload(2000, 5)
	var snapshot := gun.to_snapshot(2500)
	var client := FirearmMechanism.new(make_rifle())
	client.load_snapshot(snapshot, 10000)
	expect(client.is_reloading(), "a snapshot carries the reload")
	expect_eq(client.phase_end_msec, 11500, "and how long it has left, on the receiver's clock")


func test_shot_directions() -> void:
	var forward := Vector3(0.3, 0.1, -1.0).normalized()
	var straight := Firearm.get_shot_directions(forward, 0.0, 1, 5, 9)
	expect_eq(straight.size(), 1, "one projectile per shot by default")
	expect_vec3_near(straight[0], forward, 0.00001, "no spread fires straight down the barrel")

	var pellets := Firearm.get_shot_directions(forward, 4.0, 8, 5, 9)
	expect_eq(pellets.size(), 8, "a shotgun shot has one direction per pellet")
	var widest := 0.0
	var all_same := true
	for pellet in pellets:
		widest = maxf(widest, rad_to_deg(pellet.angle_to(forward)))
		if not pellet.is_equal_approx(pellets[0]):
			all_same = false
	expect(widest <= 4.0001, "every pellet stays inside the spread cone")
	expect(widest > 0.5, "the pellets actually spread")
	expect(not all_same, "the pellets go different ways")
	var again := Firearm.get_shot_directions(forward, 4.0, 8, 5, 9)
	expect_eq(again, pellets, "the same shooter and shot give the same pattern on every peer")
	var next_shot := Firearm.get_shot_directions(forward, 4.0, 8, 5, 10)
	expect(not next_shot[0].is_equal_approx(pellets[0]), "the next shot gets a new pattern")
	var other_peer := Firearm.get_shot_directions(forward, 4.0, 8, 6, 9)
	expect(not other_peer[0].is_equal_approx(pellets[0]), "another shooter gets a different pattern")
	var up := Firearm.get_shot_directions(Vector3.UP, 4.0, 4, 1, 1)
	expect(rad_to_deg(up[0].angle_to(Vector3.UP)) <= 4.0001, "spread works aiming straight up too")


# --- On a player -------------------------------------------------------------------------------

func spawn_with_gun(definition: WeaponDefinition, item_id: String) -> Firearm:
	if ItemRegistry.has_item(item_id):
		ItemRegistry.unregister(item_id)
	var item := ItemDefinition.new()
	item.id = item_id
	item.display_name = item_id
	item.kind = ItemDefinition.Kind.FIREARM
	item.equip_scene = load("res://scenes/weapons/rifle_m4a4.tscn")
	item.data = definition
	ItemRegistry.register(item)
	var player := await spawn()
	var inventory: ItemContainer = player.get_node("Inventory")
	inventory.set_slot(3, item_id)
	inventory.select_slot(3)
	return (player.get_node("Equipment") as EquipmentController).get_current() as Firearm


func spawn() -> CharacterBody3D:
	next_peer += 1
	fixture.players.spawn_player(next_peer)
	var player: CharacterBody3D = fixture.players.get_player(next_peer)
	# Item switch timing has its own test in equipment_test.gd; here switches are instant.
	(player.get_node("Equipment") as EquipmentController).switch_seconds = 0.0
	await physics_frame
	return player


func test_shotgun_fires_pellets() -> void:
	var shotgun := await spawn_with_gun(make_pump_shotgun(), "test_pump")
	expect(shotgun != null and shotgun.definition.projectiles_per_shot == 8, "a pump shotgun made from data alone is held")
	if shotgun == null:
		return
	var service: ProjectileService = fixture.projectile_service
	service.active_projectiles.clear()
	var rounds_before := shotgun.mechanism.get_round_count()
	expect(shotgun.fire_authoritatively(), "the server fires the shotgun")
	expect_eq(service.active_projectiles.size(), 8, "one shot launches 8 pellets")
	expect_eq(shotgun.mechanism.get_round_count(), rounds_before - 1, "8 pellets use 1 shell")
	var forward := -shotgun.muzzle.global_transform.basis.z.normalized()
	var inside := true
	for projectile: Dictionary in service.active_projectiles.values():
		if rad_to_deg((projectile.velocity as Vector3).angle_to(forward)) > 4.01:
			inside = false
	expect(inside, "every pellet flies inside the hip-fire spread")
	expect(not shotgun.fire_authoritatively(), "the pump must cycle before the next shot")
	service.active_projectiles.clear()


func test_burst_fire() -> void:
	var definition := make_rifle()
	definition.fire_mode = WeaponDefinition.FireMode.BURST
	definition.burst_count = 3
	definition.magazine_capacity = 10
	var rifle := await spawn_with_gun(definition, "test_burst")
	if rifle == null:
		expect(false, "a burst rifle is held")
		return
	var start := rifle.mechanism.get_round_count()
	var click := EquipInput.new()
	click.primary_pressed = true
	click.primary_down = true
	rifle.handle_owner_input(click)
	expect_eq(rifle.burst_remaining, 2, "one click starts a 3-round burst")
	var now := Time.get_ticks_msec()
	rifle.continue_burst(now + 50)
	expect_eq(rifle.mechanism.get_round_count(), start - 1, "the burst keeps the fire-rate cadence")
	rifle.continue_burst(now + 200)
	rifle.continue_burst(now + 400)
	rifle.continue_burst(now + 600)
	expect_eq(rifle.mechanism.get_round_count(), start - 3, "a burst fires exactly burst_count rounds")
	expect_eq(rifle.burst_remaining, 0, "and then stops")
	fixture.projectile_service.active_projectiles.clear()


func test_timed_reload_from_inventory() -> void:
	var player := await spawn()
	var inventory: ItemContainer = player.get_node("Inventory")
	var rifle := (player.get_node("Equipment") as EquipmentController).get_current() as Firearm
	var equipment: EquipmentController = player.get_node("Equipment")
	var backpack: SpatialContainer = player.get_node("Backpack")
	expect_eq(backpack.count_item("ammo_556"), 60, "players spawn with 5.56 in the backpack")
	expect_eq(inventory.count_item("ammo_556"), 0, "not in the hotbar")
	expect_eq(equipment.count_carried("ammo_556"), 60, "two magazines' worth")
	expect_eq(rifle.mechanism.get_round_count(), 30, "the rifle spawns with 1 chambered + 29")
	expect_eq(rifle.mechanism.chamber, "ammo_556", "loaded with its ammo item")
	var now := Time.get_ticks_msec() + 1000
	rifle.fire_authoritatively(0, Vector3.ZERO, 0.0, 0.0, now)
	rifle.fire_authoritatively(0, Vector3.ZERO, 0.0, 0.0, now + 200)
	expect_eq(rifle.mechanism.get_round_count(), 28, "two shots fired")
	expect_eq(Array(inventory.get_slot_state(0).get("magazine", [])).size(), 27, "the rounds left are saved into the rifle's slot")

	expect(rifle.request_reload(now + 300), "R starts a reload on the server")
	expect_eq(equipment.count_carried("ammo_556"), 60, "no ammo moves until the reload is done")
	rifle.advance(now + 2299)
	expect(rifle.mechanism.is_reloading(), "the reload takes the rifle's reload_time (2 s)")
	rifle.advance(now + 2300)
	expect(not rifle.mechanism.is_reloading(), "the reload finishes")
	expect_eq(rifle.mechanism.get_round_count(), 31, "a topped-up magazine plus the chambered round")
	expect_eq(backpack.count_item("ammo_556"), 57, "only the 3 missing rounds came out of the backpack")
	expect_eq(Array(inventory.get_slot_state(0).get("magazine", [])).size(), 30, "the slot saves the reloaded magazine")
	fixture.projectile_service.active_projectiles.clear()


func test_switching_cancels_reload() -> void:
	var player := await spawn()
	var inventory: ItemContainer = player.get_node("Inventory")
	var rifle := (player.get_node("Equipment") as EquipmentController).get_current() as Firearm
	var now := Time.get_ticks_msec() + 1000
	rifle.fire_authoritatively(0, Vector3.ZERO, 0.0, 0.0, now)
	expect(rifle.request_reload(now + 100), "a reload starts")
	inventory.select_slot(1)
	expect(not rifle.mechanism.is_reloading(), "switching weapons cancels the reload")
	inventory.select_slot(0)
	rifle.advance(now + 5000)
	expect_eq((player.get_node("Equipment") as EquipmentController).count_carried("ammo_556"), 60, "the cancelled reload used no ammo")
	expect_eq(rifle.mechanism.get_round_count(), 29, "and loaded nothing")
	fixture.projectile_service.active_projectiles.clear()


func test_looted_ammo_reloads() -> void:
	var player := await spawn()
	var inventory: ItemContainer = player.get_node("Inventory")
	var rifle := (player.get_node("Equipment") as EquipmentController).get_current() as Firearm
	(player.get_node("Equipment") as EquipmentController).take_carried("ammo_556", 60)
	var now := Time.get_ticks_msec() + 1000
	rifle.fire_authoritatively(0, Vector3.ZERO, 0.0, 0.0, now)
	expect(not rifle.request_reload(now + 100), "no ammo in the inventory, no reload")
	var loot: Node = fixture.loot_service
	var loot_id: int = loot.spawn_loot("ammo_556", 20, player.global_position)
	# The starting loadout fills the hotbar; pickups need a free slot.
	inventory.clear_slot(4)
	expect(loot.try_pickup(player.peer_id, loot_id), "the player picks up a box of 5.56")
	expect_eq(inventory.count_item("ammo_556"), 20, "the ammo is in the hotbar")
	expect(rifle.request_reload(now + 200), "looted ammo can be reloaded")
	rifle.advance(now + 2200)
	expect_eq(rifle.mechanism.get_round_count(), 31, "the rifle is topped up from the looted ammo")
	expect_eq(inventory.count_item("ammo_556"), 18, "the 2 missing rounds came out of the looted stack")
	fixture.projectile_service.active_projectiles.clear()


func test_dropped_gun_keeps_rounds() -> void:
	var player := await spawn()
	var inventory: ItemContainer = player.get_node("Inventory")
	var equipment: EquipmentController = player.get_node("Equipment")
	var rifle := equipment.get_current() as Firearm
	var now := Time.get_ticks_msec() + 1000
	for shot in range(5):
		rifle.fire_authoritatively(0, Vector3.ZERO, 0.0, 0.0, now + shot * 200)
	expect_eq(rifle.mechanism.get_round_count(), 25, "five shots fired")
	var loot: Node = fixture.loot_service
	var loot_id: int = loot.drop_slot(player.peer_id, 0)
	expect(loot_id > 0, "the rifle is dropped")
	expect_eq(inventory.get_slot_item(0), "", "its slot is empty")
	expect(equipment.get_current() == null, "and nothing is in hand")
	var dropped: Dictionary = loot.loot[loot_id]
	expect_eq(Array(dropped.state.get("magazine", [])).size(), 24, "the dropped rifle carries its rounds")

	var other := await spawn()
	other.global_position = player.global_position
	var other_inventory: ItemContainer = other.get_node("Inventory")
	other_inventory.clear_slot(0)
	expect(loot.try_pickup(other.peer_id, loot_id), "another player picks it up")
	expect_eq(other_inventory.get_slot_item(0), "rifle_ar15", "into their first free slot")
	other_inventory.select_slot(1)
	other_inventory.select_slot(0)
	var picked := (other.get_node("Equipment") as EquipmentController).get_current() as Firearm
	expect(picked != null and picked != rifle, "they hold their own instance of it")
	if picked != null:
		expect_eq(picked.mechanism.get_round_count(), 25, "with the same 25 rounds it was dropped with")
	fixture.projectile_service.active_projectiles.clear()


func test_respawn_refills_gun() -> void:
	var player := await spawn()
	var inventory: ItemContainer = player.get_node("Inventory")
	var rifle := (player.get_node("Equipment") as EquipmentController).get_current() as Firearm
	var now := Time.get_ticks_msec() + 1000
	rifle.fire_authoritatively(0, Vector3.ZERO, 0.0, 0.0, now)
	var equipment: EquipmentController = player.get_node("Equipment")
	equipment.take_carried("ammo_556", 60)
	expect_eq(equipment.count_carried("ammo_556"), 0, "the ammo is used up")
	expect_eq((player.get_node("Backpack") as SpatialContainer).count_item("ammo_545"), 60, "an empty box leaves the backpack; the 5.45 box stays")
	equipment.reset_loadout()
	expect_eq(rifle.mechanism.get_round_count(), 30, "a respawn refills the rifle in hand")
	expect_eq(equipment.count_carried("ammo_556"), 60, "and the ammo")
	fixture.projectile_service.active_projectiles.clear()


## Aiming down sights the view stays level (only a lean tilts it), the front sight sits on the
## centre of the view, and the barrel is parallel to it, aimed or not. Shots go down the barrel.
func test_aimed_shots_follow_the_sights() -> void:
	var player := await spawn()
	var rifle := (player.get_node("Equipment") as EquipmentController).get_current() as Firearm
	expect(rifle != null and rifle.front_sight != null, "the rifle has a front sight marker")
	if rifle == null or rifle.front_sight == null:
		return
	player.camera.current = true
	player.set_ads_active(true)
	for frame in range(90):
		await physics_frame
	await process_frame
	var view: Basis = player.camera.global_basis.orthonormalized()
	expect_near(rad_to_deg(atan2(view.x.y, view.y.y)), 0.0, 0.5, "the aimed view is not tilted")
	var aimed_barrel := -rifle.muzzle.global_transform.basis.z.normalized()
	expect(rad_to_deg(aimed_barrel.angle_to(-view.z.normalized())) < 0.05, "aimed, the barrel is parallel to the view")

	var bullet := rifle.definition.bullet
	expect(rifle.get_fire_direction(player, bullet).is_equal_approx(aimed_barrel), "aimed shots go straight out of the barrel")
	var sight: Vector3 = player.camera.global_transform.affine_inverse() * rifle.front_sight.global_position
	expect(Vector2(sight.x, sight.y).length() < 0.005, "and the front sight sits on the centre of the view")

	player.set_lean_target(1.0)
	for frame in range(90):
		await physics_frame
	await process_frame
	view = player.camera.global_basis.orthonormalized()
	expect_near(absf(rad_to_deg(atan2(view.x.y, view.y.y))), player.LEAN_CAMERA_ROLL_DEGREES, 0.5, "a lean still tilts the view")
	player.set_lean_target(0.0)
	player.set_ads_active(false)
	for frame in range(90):
		await physics_frame
	await process_frame
	var hip_barrel := -rifle.muzzle.global_transform.basis.z.normalized()
	expect(rad_to_deg(hip_barrel.angle_to(-player.camera.global_basis.z.normalized())) < 0.05, "from the hip the barrel is parallel to the view")
	player.camera.current = false
	expect(rifle.get_fire_direction(player, bullet).is_equal_approx(-rifle.muzzle.global_transform.basis.z.normalized()), "from the hip shots go straight out of the barrel")


## The AK-74M is its own item with its own 5.45 ammo, and its barrel lines up with the view like
## the M4A4's, aimed or not.
func test_ak74m_item() -> void:
	var item := ItemRegistry.get_item("rifle_ak74m")
	expect(item != null and item.kind == ItemDefinition.Kind.FIREARM, "the AK-74M is a firearm item")
	if item == null:
		return
	var definition := item.data as WeaponDefinition
	expect(definition != null and definition.ammo_item_id == "ammo_545", "it loads 5.45")
	expect(ItemRegistry.get_item("ammo_545") != null, "and 5.45 ammo exists")
	var player := await spawn()
	var inventory: ItemContainer = player.get_node("Inventory")
	inventory.set_slot(3, "rifle_ak74m")
	inventory.select_slot(3)
	await physics_frame
	var ak := (player.get_node("Equipment") as EquipmentController).get_current() as Firearm
	expect(ak != null and ak.definition == definition, "a player can hold it")
	if ak == null:
		return
	player.camera.current = true
	for aiming: bool in [false, true]:
		player.set_ads_active(aiming)
		for frame in range(90):
			await physics_frame
		await process_frame
		var barrel: Vector3 = -ak.muzzle.global_transform.basis.z.normalized()
		var view: Vector3 = -player.camera.global_basis.z.normalized()
		expect(rad_to_deg(barrel.angle_to(view)) < 0.05, "its barrel is parallel to the view (aiming: %s)" % aiming)
	var sight: Vector3 = player.camera.global_transform.affine_inverse() * ak.front_sight.global_position
	expect(Vector2(sight.x, sight.y).length() < 0.005, "aimed, its front sight sits on the centre of the view")
	player.set_ads_active(false)
	player.camera.current = false
