extends "res://tests/test_case.gd"
## Bullets going through players and bots: armor and bodies use up penetration, and with it the same
## share of speed and damage, until the bullet stops. Walls still stop them.

const RIFLE_BULLET := "res://resources/weapons/bullet_545.tres"
const RIFLE_BULLET_556 := "res://resources/weapons/bullet_556.tres"
const PISTOL_BULLET := "res://resources/weapons/bullet_9mm.tres"
const PISTOL_BULLET_9X18 := "res://resources/weapons/bullet_9x18mm.tres"
const SHRAPNEL := "res://resources/weapons/shrapnel.tres"

var fixture: RefCounted
var next_peer: int = 70


func run_tests() -> Variant:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	await physics_frame
	test_bullet_data()
	await test_chain_through_bots()
	await test_no_penetration_stops()
	await test_exit_penetration()
	await test_wall_stops()
	fixture.dispose()
	return true


func make_bullet(penetration: float) -> BulletInstance:
	var definition := BulletDefinition.new()
	definition.damage = 40.0
	definition.muzzle_velocity = 100.0
	definition.maximum_range = 40.0
	definition.gravity_scale = 0.0
	definition.penetration = penetration
	return BulletInstance.new(definition, 1)


func lost_health(dummy: CharacterBody3D) -> float:
	var health := dummy.get_node("Health") as HealthComponent
	return health.maximum_health - health.current_health


func fly(ps: ProjectileService, ticks: int = 8) -> void:
	for index in range(ticks):
		ps.simulate_projectiles(0.1)


func test_bullet_data() -> void:
	var expected: Dictionary[String, float] = {
		RIFLE_BULLET: 35.0, RIFLE_BULLET_556: 38.0, PISTOL_BULLET: 25.0, PISTOL_BULLET_9X18: 18.0, SHRAPNEL: 25.0,
	}
	for path in expected:
		expect_near((load(path) as BulletDefinition).penetration, expected[path], 0.001, "%s penetration" % path)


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
	var id := ps.spawn_projectile(1, make_bullet(50.0), Vector3(0.0, 1.0, -5.0), Vector3.FORWARD, no_rids)
	expect(id > 0, "the bullet is fired")
	ps.simulate_projectiles(0.1)
	expect_near((ps.active_projectiles[id].velocity as Vector3).length(), 60.0, 0.01, "going through a body slows it")
	expect_near(float(ps.active_projectiles[id].penetration), 30.0, 0.01, "and takes 20 penetration")
	ps.simulate_projectiles(0.1)
	expect(ps.active_projectiles.has(id), "a bullet going through a body doesn't end there")
	fly(ps)
	expect_near(lost_health(first), 40.0, 0.01, "the first bot takes the full damage")
	expect_near(lost_health(second), 24.0, 0.01, "the second takes 60% of it")
	expect_near(lost_health(third), 8.0, 0.01, "the third 20%")
	expect(impacts.has(id), "where the bullet ends")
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
	var id := ps.spawn_projectile(1, make_bullet(19.0), Vector3(5.0, 1.0, -5.0), Vector3.FORWARD, no_rids)
	fly(ps)
	expect_near(lost_health(first), 40.0, 0.01, "the first bot is hit")
	expect_near(lost_health(second), 0.0, 0.01, "a bullet with less than 20 penetration stops in it")
	expect(not ps.active_projectiles.has(id), "and is gone")
	first.queue_free()
	second.queue_free()
	await physics_frame


func test_exit_penetration() -> void:
	var combat: CombatService = fixture.combat_service
	next_peer += 1
	fixture.players.spawn_player(next_peer)
	await physics_frame
	var player: CharacterBody3D = fixture.players.get_player(next_peer)
	var torso := player.find_child("TorsoHitbox", true, false)
	var stomach := player.find_child("StomachHitbox", true, false)
	var head := player.find_child("HeadHitbox", true, false)
	expect_near(combat.get_exit_penetration(torso, 35.0), 15.0, 0.001, "an unarmored body takes 20 penetration")
	expect_near(combat.get_exit_penetration(torso, 18.0), 0.0, 0.001, "and stops anything below that")
	expect_near(combat.get_exit_penetration(player, 35.0), 0.0, 0.001, "the movement body is not a hitbox")

	var equipment := player.get_node("Equipment") as EquipmentController
	var armor := player.get_node("Armor") as ArmorComponent
	expect(equipment.give_bought(ItemRegistry.get_item("body_armor"), 1), "body armor put on")
	expect(equipment.give_bought(ItemRegistry.get_item("helmet"), 1), "helmet put on")
	expect_near(combat.get_exit_penetration(torso, 35.0), 0.0, 0.001, "armor that stops part of a bullet ends it")
	expect_near(combat.get_exit_penetration(torso, 60.0), 0.0, 0.001, "class 4 and the body use up 60")
	expect_near(combat.get_exit_penetration(head, 60.0), 10.0, 0.001, "class 3 and the head 50")
	expect_near(combat.get_exit_penetration(stomach, 35.0), 15.0, 0.001, "the stomach is not armored")
	armor.absorb("torso", 40.0)
	expect_near(combat.get_exit_penetration(torso, 60.0), 10.0, 0.001, "worn armor counts a class lower")
	armor.absorb("torso", 35.0)
	expect_near(combat.get_exit_penetration(torso, 35.0), 15.0, 0.001, "destroyed armor no longer counts")

	var rids := combat.get_actor_collision_rids(torso)
	expect(rids.has((torso as CollisionObject3D).get_rid()), "the actor's hitboxes are excluded after a pass")
	expect(rids.has((head as CollisionObject3D).get_rid()), "all of them")
	expect(rids.has(player.get_rid()), "and its body")


func test_wall_stops() -> void:
	var combat: CombatService = fixture.combat_service
	var wall: StaticBody3D = fixture.add_wall(Vector3(0.0, 0.0, -30.0), Vector3(2.0, 2.0, 0.2))
	expect_near(combat.get_exit_penetration(wall, 60.0), 0.0, 0.001, "walls stop bullets")
	wall.queue_free()
