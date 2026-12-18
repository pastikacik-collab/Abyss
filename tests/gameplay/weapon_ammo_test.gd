extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	use_server_peer()
	var bullet_definition_script: GDScript = load("res://scripts/weapons/bullet_definition.gd")
	var bullet_instance_script: GDScript = load("res://scripts/weapons/bullet_instance.gd")
	var weapon_definition_script: GDScript = load("res://scripts/weapons/weapon_definition.gd")
	var weapon_magazine_script: GDScript = load("res://scripts/weapons/weapon_magazine.gd")

	var bullet_definition: Resource = bullet_definition_script.new()
	var weapon_definition: Resource = weapon_definition_script.new()
	weapon_definition.fire_rate_rpm = 600.0
	weapon_definition.magazine_capacity = 2
	weapon_definition.starting_reserve_magazines = 1
	weapon_definition.bullet = bullet_definition

	# WeaponMagazine unit tests
	var neg_mag: RefCounted = weapon_magazine_script.new(-5)
	expect_eq(neg_mag.capacity, 0, "negative magazine capacity should clamp to 0")
	expect(not neg_mag.load_round(bullet_definition), "0-capacity magazine should reject rounds")
	expect(neg_mag.take_round() == null, "empty magazine take_round should return null")

	var mag: RefCounted = weapon_magazine_script.new(2)
	expect(not mag.load_round(null), "magazine should reject null bullet definition")
	expect(mag.load_round(bullet_definition), "first round should load")
	expect(mag.load_round(bullet_definition), "second round should load")
	expect(not mag.load_round(bullet_definition), "third round should fail capacity check")
	expect_eq(mag.get_round_count(), 2, "magazine count should be 2")
	var popped_a: RefCounted = mag.take_round()
	var popped_b: RefCounted = mag.take_round()
	expect(popped_a != null and popped_b != null, "take_round should return loaded BulletInstances")
	expect_eq(popped_a.serial_number, 2, "take_round should pop LIFO top round")
	expect_eq(popped_b.serial_number, 1, "second take_round should pop serial 1")
	expect(mag.take_round() == null, "emptied magazine should return null")

	var direct_bullet: RefCounted = bullet_instance_script.new(bullet_definition, 42)
	expect_eq(direct_bullet.serial_number, 42, "BulletInstance should store serial number")

	# Weapon (server ammo) needs ProjectileService at its production path.
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)

	# Guard checks before initialization
	var uninit_weapon: Node3D = make_weapon(fixture, null)
	expect(not uninit_weapon.initialize_starter_loadout(), "null definition should fail initialization")
	expect(uninit_weapon.take_authoritative_round(1000) == null, "uninitialized weapon should not fire")
	expect(not uninit_weapon.reload_authoritatively(1), "uninitialized weapon should not reload")
	expect_eq(uninit_weapon.get_ammo_snapshot().get("magazine_rounds", -1), 0, "uninitialized snapshot has 0 rounds")
	uninit_weapon.free()

	var no_bullet_def: Resource = weapon_definition_script.new()
	var no_bullet_weapon: Node3D = make_weapon(fixture, no_bullet_def)
	expect(not no_bullet_weapon.initialize_starter_loadout(), "weapon definition without bullet should fail init")
	no_bullet_weapon.free()

	# Full fire/cooldown/reload lifecycle (the server loads the weapon in _ready)
	var weapon: Node3D = make_weapon(fixture, weapon_definition)
	expect(weapon.loadout_initialized, "starter loadout should initialize on the server")
	expect(not weapon.initialize_starter_loadout(), "starter loadout should not initialize twice")
	expect(weapon.chambered_round != null, "first round should be chambered")
	expect_eq(weapon.loaded_magazine.get_round_count(), 1, "loaded magazine should have remaining round")

	expect(weapon.take_authoritative_round(1000) != null, "first shot should fire")
	expect(weapon.chambered_round != null, "second round should auto-chamber")
	expect(weapon.take_authoritative_round(1050) == null, "shot within 100ms RPM cooldown should be rejected")
	expect(weapon.take_authoritative_round(1100) != null, "shot at 100ms cooldown boundary should fire")
	expect(weapon.chambered_round == null, "chamber should be empty after last round")
	expect(weapon.take_authoritative_round(1200) == null, "dry weapon should not fire")

	expect(weapon.reload_authoritatively(1), "reload with 1 reserve magazine should succeed")
	expect(weapon.chambered_round != null, "reload on empty chamber should chamber a round")
	expect_eq(weapon.loaded_magazine.get_round_count(), 1, "reloaded magazine should have 1 remaining round")
	expect(not weapon.reload_authoritatively(1), "reload with empty reserve should fail")

	var ammo_snapshot: Dictionary = weapon.get_ammo_snapshot()
	expect_eq(ammo_snapshot.get("chambered", false), true, "snapshot should report chambered=true")
	expect_eq(ammo_snapshot.get("magazine_rounds", -1), 1, "snapshot should report 1 round in magazine")
	expect_eq((ammo_snapshot.get("reserve_magazine_rounds", []) as Array).size(), 0, "snapshot should report 0 reserves")

	# Tactical reload keeping partially filled magazine in reserve
	var tac_weapon: Node3D = make_weapon(fixture, weapon_definition)
	expect(tac_weapon.loadout_initialized, "tactical weapon should initialize")
	expect(tac_weapon.reload_authoritatively(1), "tactical reload with non-empty mag should swap and keep partial mag")
	var tac_snap: Dictionary = tac_weapon.get_ammo_snapshot()
	expect_eq((tac_snap.get("reserve_magazine_rounds", []) as Array).size(), 1, "partial mag should return to reserve")
	expect_eq((tac_snap.get("reserve_magazine_rounds", []) as Array)[0], 1, "returned mag should retain 1 round")

	# Client ammo prediction mirrors the server's magazine rules
	var client_weapon: Node3D = make_weapon(fixture, weapon_definition)
	client_weapon.client_ammo_known = false
	expect(client_weapon.initialize_client_ammo_prediction(), "client prediction initializes from the definition")
	expect(client_weapon.consume_client_round(1000), "client predicts the first shot")
	expect(not client_weapon.consume_client_round(1050), "client respects the RPM cooldown")
	expect(client_weapon.consume_client_round(1100), "client predicts the second shot")
	expect(not client_weapon.consume_client_round(1200), "client predicts an empty weapon")
	expect(client_weapon.predict_client_reload(), "client predicts a reload from reserve")
	expect(client_weapon.client_chambered_round, "predicted reload chambers a round")

	weapon.free()
	tac_weapon.free()
	client_weapon.free()
	fixture.dispose()
	return true


## A bare Weapon (muzzle only, no audio) parented under the fixture world.
func make_weapon(fixture: RefCounted, weapon_definition: Resource) -> Node3D:
	var weapon: Node3D = (load("res://scripts/weapons/weapon.gd") as GDScript).new()
	weapon.definition = weapon_definition
	var muzzle := Node3D.new()
	muzzle.name = "muzzle"
	weapon.add_child(muzzle)
	fixture.world.add_child(weapon)
	return weapon
