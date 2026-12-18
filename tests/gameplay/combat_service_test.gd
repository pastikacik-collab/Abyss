extends "res://tests/test_case.gd"
## Server firing (Firearm.fire_authoritatively) and CombatService hit resolution.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(_peer_id: int) -> String:
	return "Tester"
"""


func run_tests() -> Variant:
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")
	var bullet_def_script: GDScript = load("res://scripts/weapons/bullet_definition.gd")
	var bullet_inst_script: GDScript = load("res://scripts/weapons/bullet_instance.gd")

	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	var combat: Node = fixture.combat_service
	var ps: Node3D = fixture.projectile_service

	fixture.match_director.start_match()
	# Remote peers (not the server's own id 1), so the real mouse never drives them.
	fixture.players.spawn_player(10)
	fixture.players.spawn_player(20)
	fixture.match_director.register_player(10, 0)
	fixture.match_director.register_player(20, 1)
	var shooter: CharacterBody3D = fixture.players.get_player(10)
	var target: CharacterBody3D = fixture.players.get_player(20)
	shooter.global_position = Vector3.ZERO
	target.global_position = Vector3(0.0, 0.0, -10.0)
	var weapon: Node3D = shooter.get_equipped_weapon()
	expect(weapon != null, "players spawn holding a weapon")

	# Firing guards
	shooter.state.status = player_state_script.LifeStatus.INCAPACITATED
	expect(not weapon.fire_authoritatively(), "incapacitated player cannot fire")
	shooter.state.status = player_state_script.LifeStatus.ALIVE
	shooter.hotbar.clear_slot(4)
	shooter.hotbar.select_slot(4)
	expect(not weapon.fire_authoritatively(), "holstered weapon cannot fire")
	shooter.hotbar.select_slot(0)
	expect(not weapon.fire_authoritatively(1, Vector3(NAN, 0.0, 0.0), 0.0, 0.0), "NaN client muzzle rejected")
	var muzzle_pos: Vector3 = weapon.muzzle.global_position
	expect(not weapon.fire_authoritatively(2, muzzle_pos + Vector3(10.0, 0.0, 0.0), 0.0, 0.0), "distant client muzzle rejected")

	# Valid fire spawns a projectile that ignores the shooter's own body and hitboxes
	weapon.mechanism.last_shot_msec = -1
	expect(weapon.fire_authoritatively(3, muzzle_pos + Vector3(0.1, 0.0, 0.0), 0.0, 0.0), "valid near-muzzle shot succeeds")
	expect_eq(ps.active_projectiles.size(), 1, "one projectile spawned in ProjectileService")
	var proj: Dictionary = ps.active_projectiles.values()[0]
	var excluded: Array = proj.excluded_rids
	expect(excluded.has(shooter.get_rid()), "shooter body RID excluded from projectile raycast")
	var own_head: Area3D = shooter.find_child("HeadHitbox", true, false)
	expect(excluded.has(own_head.get_rid()), "shooter HeadHitbox RID excluded")
	ps.active_projectiles.clear()

	# apply_projectile_hit guards
	var bdef: Resource = bullet_def_script.new()
	bdef.damage = 60.0
	var bullet: RefCounted = bullet_inst_script.new(bdef, 1)
	expect(not combat.apply_projectile_hit(null, bullet, 1.0), "null collider rejected")
	expect(not combat.apply_projectile_hit(target, null, 1.0), "null bullet rejected")
	expect(not combat.apply_projectile_hit(target, bullet, 1.0), "a player's capsule is not a hitbox")
	var bare_node := Node3D.new()
	fixture.world.add_child(bare_node)
	expect(not combat.apply_projectile_hit(bare_node, bullet, 1.0), "collider without Health rejected")
	bare_node.free()
	expect(not combat.apply_projectile_hit(RefCounted.new(), bullet, 1.0), "non-Node3D collider rejected")

	# Head hit: 60 x2 head multiplier = 120 -> head part and health to 0 -> incapacitated
	var health: Node = target.get_node("Health")
	var head_hitbox: Area3D = target.find_child("HeadHitbox", true, false)
	var torso_hitbox: Area3D = target.find_child("TorsoHitbox", true, false)
	expect(combat.apply_projectile_hit(head_hitbox, bullet, 1.0, 10), "head hitbox resolves player health")
	expect_near(float(health.body_part_health["head"]), 0.0, 0.01, "head takes double damage")
	expect_eq(target.state.status, player_state_script.LifeStatus.INCAPACITATED, "target is INCAPACITATED")
	expect(combat.apply_projectile_hit(torso_hitbox, bullet, 1.0, 10), "a hit on a downed player eliminates them")
	expect(fixture.players.get_player(20) == null, "eliminated player removed from PlayerRegistry")
	expect_eq(fixture.game_root.get("eliminations"), [[10, 20]], "the shooter gets exactly one kill")
	expect(not combat.apply_projectile_hit(torso_hitbox, bullet, 1.0, 10), "the dead body takes no more hits")
	expect_eq(fixture.match_director.phase, fixture.match_director.Phase.COMPLETE, "match completes after eliminating enemy team")

	# Bot elimination via apply_projectile_hit
	var bot_id: int = fixture.bots.spawn_bot(Vector3(5.0, 0.0, 5.0))
	var bot: CharacterBody3D = fixture.bots.bots[bot_id]
	bdef.damage = 100.0
	expect(combat.apply_projectile_hit(bot, bullet, 1.0), "first lethal hit incapacitates bot")
	expect(combat.apply_projectile_hit(bot, bullet, 1.0), "second hit eliminates and removes bot")
	expect(not fixture.bots.bots.has(bot_id), "eliminated bot removed from BotDirector")

	# Dry weapon & projectile capacity cap
	weapon.mechanism.last_shot_msec = -1
	var saved_round: String = weapon.mechanism.chamber
	weapon.mechanism.chamber = ""
	expect(not weapon.fire_authoritatively(), "dry weapon cannot fire")
	weapon.mechanism.chamber = saved_round
	for i in range(ps.MAX_ACTIVE_PROJECTILES):
		ps.active_projectiles[10000 + i] = {}
	expect(not weapon.fire_authoritatively(), "fire rejected at MAX_ACTIVE_PROJECTILES")
	ps.active_projectiles.clear()

	# Non-server guards
	use_client_peer()
	expect(not weapon.fire_authoritatively(), "clients cannot fire authoritatively")
	expect(not combat.apply_projectile_hit(head_hitbox, bullet, 1.0), "non-server apply_projectile_hit returns false")
	use_server_peer()

	fixture.dispose()
	return true
