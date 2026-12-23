extends "res://tests/test_case.gd"
## Bullets going through players and bots: each body they pass keeps a share of the damage for the
## next one, smaller when the part hit had armor. Walls still stop them.

const RIFLE_BULLET := "res://resources/weapons/bullet_545.tres"
const RIFLE_BULLET_556 := "res://resources/weapons/bullet_556.tres"
const PISTOL_BULLET := "res://resources/weapons/bullet_9mm.tres"
const PISTOL_BULLET_9X18 := "res://resources/weapons/bullet_9x18mm.tres"

var fixture: RefCounted
var next_peer: int = 70


func run_tests() -> Variant:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	await physics_frame
	test_bullet_data()
	await test_chain_through_bots()
	await test_no_penetration_stops()
	await test_armored_retention()
	await test_wall_stops()
	fixture.dispose()
	return true


func make_bullet(armored: float, unarmored: float) -> BulletInstance:
	var definition := BulletDefinition.new()
	definition.damage = 40.0
	definition.muzzle_velocity = 100.0
	definition.maximum_range = 40.0
	definition.gravity_scale = 0.0
	definition.penetration_retention_armored = armored
	definition.penetration_retention_unarmored = unarmored
	return BulletInstance.new(definition, 1)


func lost_health(dummy: CharacterBody3D) -> float:
	var health := dummy.get_node("Health") as HealthComponent
	return health.maximum_health - health.current_health


func fly(ps: ProjectileService, ticks: int = 8) -> void:
	for index in range(ticks):
		ps.simulate_projectiles(0.1)


func test_bullet_data() -> void:
	for path in [RIFLE_BULLET, RIFLE_BULLET_556]:
		var rifle := load(path) as BulletDefinition
		expect_near(rifle.penetration_retention_armored, 0.4, 0.001, "%s keeps 40%% through armor" % path)
		expect_near(rifle.penetration_retention_unarmored, 0.6, 0.001, "%s keeps 60%% without" % path)
	for path in [PISTOL_BULLET, PISTOL_BULLET_9X18]:
		var pistol := load(path) as BulletDefinition
		expect_near(pistol.penetration_retention_armored, 0.5, 0.001, "%s keeps 50%% through armor" % path)
		expect_near(pistol.penetration_retention_unarmored, 0.7, 0.001, "%s keeps 70%% without" % path)
	expect_near(BulletDefinition.new().penetration_retention_unarmored, 0.0, 0.001, "other bullets stop in the first body")


func test_chain_through_bots() -> void:
	var ps: ProjectileService = fixture.projectile_service
	var first: CharacterBody3D = fixture.add_target_dummy(Vector3(0.0, 0.0, -10.0), false, true)
	var second: CharacterBody3D = fixture.add_target_dummy(Vector3(0.0, 0.0, -13.0), false, true)
	var third: CharacterBody3D = fixture.add_target_dummy(Vector3(0.0, 0.0, -16.0), false, true)
	await physics_frame
	var no_rids: Array[RID] = []
	var impacts: Array[int] = []
	var on_impact := func(id: int, _position: Vector3) -> void: impacts.append(id)
	ps.projectile_impact.connect(on_impact)
	var id := ps.spawn_projectile(1, make_bullet(0.4, 0.6), Vector3(0.0, 1.0, -5.0), Vector3.FORWARD, no_rids)
	expect(id > 0, "the bullet is fired")
	fly(ps)
	expect_near(lost_health(first), 40.0, 0.01, "the first bot takes the full damage")
	expect_near(lost_health(second), 24.0, 0.01, "the second takes 60% of it")
	expect_near(lost_health(third), 14.4, 0.01, "the third 60% of that")
	expect(not impacts.has(id), "a bullet going through a body doesn't end there")
	ps.projectile_impact.disconnect(on_impact)
	for dummy in [first, second, third]:
		dummy.queue_free()
	await physics_frame


func test_no_penetration_stops() -> void:
	var ps: ProjectileService = fixture.projectile_service
	var first: CharacterBody3D = fixture.add_target_dummy(Vector3(5.0, 0.0, -10.0), false, true)
	var second: CharacterBody3D = fixture.add_target_dummy(Vector3(5.0, 0.0, -13.0), false, true)
	await physics_frame
	var no_rids: Array[RID] = []
	var id := ps.spawn_projectile(1, make_bullet(0.0, 0.0), Vector3(5.0, 1.0, -5.0), Vector3.FORWARD, no_rids)
	fly(ps)
	expect_near(lost_health(first), 40.0, 0.01, "the first bot is hit")
	expect_near(lost_health(second), 0.0, 0.01, "a bullet without penetration stops in it")
	expect(not ps.active_projectiles.has(id), "and is gone")
	first.queue_free()
	second.queue_free()
	await physics_frame


func test_armored_retention() -> void:
	var combat: CombatService = fixture.combat_service
	next_peer += 1
	fixture.players.spawn_player(next_peer)
	await physics_frame
	var player: CharacterBody3D = fixture.players.get_player(next_peer)
	var torso := player.find_child("TorsoHitbox", true, false)
	var stomach := player.find_child("StomachHitbox", true, false)
	var head := player.find_child("HeadHitbox", true, false)
	var rifle := load(RIFLE_BULLET) as BulletDefinition
	var pistol := load(PISTOL_BULLET) as BulletDefinition
	expect_near(combat.get_penetration_retention(torso, rifle), 0.6, 0.001, "an unarmored torso lets a rifle bullet keep 60%")
	expect_near(combat.get_penetration_retention(torso, pistol), 0.7, 0.001, "and a pistol bullet 70%")
	expect_near(combat.get_penetration_retention(player, rifle), 0.0, 0.001, "the movement body is not a hitbox")

	var equipment := player.get_node("Equipment") as EquipmentController
	expect(equipment.give_bought(ItemRegistry.get_item("body_armor"), 1), "body armor put on")
	expect(equipment.give_bought(ItemRegistry.get_item("helmet"), 1), "helmet put on")
	expect_near(combat.get_penetration_retention(torso, rifle), 0.4, 0.001, "body armor: a rifle bullet keeps 40%")
	expect_near(combat.get_penetration_retention(torso, pistol), 0.5, 0.001, "and a pistol bullet 50%")
	expect_near(combat.get_penetration_retention(head, rifle), 0.4, 0.001, "a helmet counts as armor on the head")
	expect_near(combat.get_penetration_retention(stomach, rifle), 0.6, 0.001, "the stomach is not armored")

	(player.get_node("Health") as HealthComponent).apply_body_part_damage("torso", 75.0)
	expect_near((player.get_node("Armor") as ArmorComponent).get_armor("torso"), 0.0, 0.01, "the body armor is destroyed")
	expect_near(combat.get_penetration_retention(torso, rifle), 0.6, 0.001, "destroyed armor no longer counts")

	var rids := combat.get_actor_collision_rids(torso)
	expect(rids.has((torso as CollisionObject3D).get_rid()), "the actor's hitboxes are excluded after a pass")
	expect(rids.has((head as CollisionObject3D).get_rid()), "all of them")
	expect(rids.has(player.get_rid()), "and its body")


func test_wall_stops() -> void:
	var combat: CombatService = fixture.combat_service
	var wall: StaticBody3D = fixture.add_wall(Vector3(0.0, 0.0, -30.0), Vector3(2.0, 2.0, 0.2))
	expect_near(combat.get_penetration_retention(wall, load(RIFLE_BULLET) as BulletDefinition), 0.0, 0.001, "walls stop bullets")
	wall.queue_free()
