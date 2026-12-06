extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	use_server_peer()
	var bullet_definition_script: GDScript = load("res://scripts/weapons/bullet_definition.gd")
	var bullet_instance_script: GDScript = load("res://scripts/weapons/bullet_instance.gd")
	var weapon_definition_script: GDScript = load("res://scripts/weapons/weapon_definition.gd")
	var weapon_magazine_script: GDScript = load("res://scripts/weapons/weapon_magazine.gd")
	var weapon_controller_script: GDScript = load("res://scripts/weapons/weapon_controller.gd")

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

	# WeaponController guard checks before initialization
	var uninit_weapon: Node3D = weapon_controller_script.new()
	root.add_child(uninit_weapon)
	expect(not uninit_weapon.initialize_starter_loadout(), "null definition should fail initialization")
	expect(uninit_weapon.fire(1000) == null, "uninitialized weapon should not fire")
	expect(not uninit_weapon.reload(), "uninitialized weapon should not reload")
	expect_eq(uninit_weapon.get_ammo_snapshot().get("magazine_rounds", -1), 0, "uninitialized snapshot has 0 rounds")
	uninit_weapon.free()

	var no_bullet_def: Resource = weapon_definition_script.new()
	var no_bullet_weapon: Node3D = weapon_controller_script.new()
	no_bullet_weapon.definition = no_bullet_def
	root.add_child(no_bullet_weapon)
	expect(not no_bullet_weapon.initialize_starter_loadout(), "weapon definition without bullet should fail init")
	no_bullet_weapon.free()

	# Full fire/cooldown/reload lifecycle
	var weapon: Node3D = weapon_controller_script.new()
	weapon.definition = weapon_definition
	root.add_child(weapon)

	expect(weapon.initialize_starter_loadout(), "starter loadout should initialize")
	expect(not weapon.initialize_starter_loadout(), "starter loadout should not initialize twice")
	expect(weapon.chambered_round != null, "first round should be chambered")
	expect_eq(weapon.loaded_magazine.get_round_count(), 1, "loaded magazine should have remaining round")

	expect(weapon.fire(1000) != null, "first shot should fire")
	expect(weapon.chambered_round != null, "second round should auto-chamber")
	expect(weapon.fire(1050) == null, "shot within 100ms RPM cooldown should be rejected")
	expect(weapon.fire(1100) != null, "shot at 100ms cooldown boundary should fire")
	expect(weapon.chambered_round == null, "chamber should be empty after last round")
	expect(weapon.fire(1200) == null, "dry weapon should not fire")

	expect(weapon.reload(), "reload with 1 reserve magazine should succeed")
	expect(weapon.chambered_round != null, "reload on empty chamber should chamber a round")
	expect_eq(weapon.loaded_magazine.get_round_count(), 1, "reloaded magazine should have 1 remaining round")
	expect(not weapon.reload(), "reload with empty reserve should fail")

	var ammo_snapshot: Dictionary = weapon.get_ammo_snapshot()
	expect_eq(ammo_snapshot.get("chambered", false), true, "snapshot should report chambered=true")
	expect_eq(ammo_snapshot.get("magazine_rounds", -1), 1, "snapshot should report 1 round in magazine")
	expect_eq((ammo_snapshot.get("reserve_magazine_rounds", []) as Array).size(), 0, "snapshot should report 0 reserves")

	# Tactical reload keeping partially filled magazine in reserve
	weapon_definition.starting_reserve_magazines = 1
	var tac_weapon: Node3D = weapon_controller_script.new()
	tac_weapon.definition = weapon_definition
	root.add_child(tac_weapon)
	expect(tac_weapon.initialize_starter_loadout(), "tactical weapon should initialize")
	expect(tac_weapon.reload(), "tactical reload with non-empty mag should swap and keep partial mag")
	var tac_snap: Dictionary = tac_weapon.get_ammo_snapshot()
	expect_eq((tac_snap.get("reserve_magazine_rounds", []) as Array).size(), 1, "partial mag should return to reserve")
	expect_eq((tac_snap.get("reserve_magazine_rounds", []) as Array)[0], 1, "returned mag should retain 1 round")

	weapon.free()
	tac_weapon.free()
	return true
