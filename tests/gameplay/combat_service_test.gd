extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")
	var bullet_def_script: GDScript = load("res://scripts/weapons/bullet_definition.gd")
	var bullet_inst_script: GDScript = load("res://scripts/weapons/bullet_instance.gd")

	var fixture: RefCounted = world_fixture_script.create(self, false)
	var combat: Node = fixture.combat_service
	var ps: Node3D = fixture.projectile_service

	fixture.match_director.start_match()
	fixture.players.spawn_player(1)
	fixture.players.spawn_player(2)
	fixture.match_director.register_player(1, 0)
	fixture.match_director.register_player(2, 1)

	var shooter: CharacterBody3D = fixture.players.get_player(1)
	shooter.position = Vector3.ZERO
	shooter.rotation.y = 0.0
	shooter.server_aim_pitch = 0.0

	# Invalid peer / state / muzzle checks
	expect(not combat.fire_for_peer(999), "missing peer cannot fire")
	shooter.state.status = player_state_script.LifeStatus.INCAPACITATED
	expect(not combat.fire_for_peer(1), "incapacitated player cannot fire")
	shooter.state.status = player_state_script.LifeStatus.ALIVE

	expect(not combat.resolve_fire(1, Vector3(NAN, 0.0, 0.0), true, 1), "NaN client muzzle rejected")
	expect(not combat.resolve_fire(1, Vector3(10.0, 0.0, 0.0), true, 2), "distant client muzzle rejected")

	# Valid fire spawns projectile and consumes chambered round
	var muzzle_pos: Vector3 = shooter.weapon_muzzle.global_position
	expect(combat.resolve_fire(1, muzzle_pos + Vector3(0.1, 0.0, 0.0), true, 3), "valid near-muzzle shot succeeds")
	expect_eq(ps.active_projectiles.size(), 1, "one projectile spawned in ProjectileService")
	var proj: Dictionary = ps.active_projectiles.values()[0]
	var excluded: Array = proj.excluded_rids
	expect(excluded.has(shooter.get_rid()), "shooter body RID excluded from projectile raycast")
	expect(excluded.has(shooter.get_node("Head/HeadHitbox").get_rid()), "shooter HeadHitbox RID excluded")
	ps.active_projectiles.clear()

	# apply_projectile_hit guards
	var bdef: Resource = bullet_def_script.new()
	bdef.damage = 60.0
	var bullet: RefCounted = bullet_inst_script.new(bdef, 1)
	expect(not combat.apply_projectile_hit(null, bullet, 1.0), "null collider rejected")
	expect(not combat.apply_projectile_hit(shooter, null, 1.0), "null bullet rejected")

	var bare_node := Node3D.new()
	fixture.world.add_child(bare_node)
	expect(not combat.apply_projectile_hit(bare_node, bullet, 1.0), "collider without Health rejected")
	bare_node.free()

	# HeadHitbox hit on player 2 (2 hits: 60 -> 40HP, 60 -> 0HP INCAP, 3rd hit -> ELIMINATED)
	var target: CharacterBody3D = fixture.players.get_player(2)
	var head_hitbox: Area3D = target.get_node("Head/HeadHitbox")
	expect(combat.apply_projectile_hit(head_hitbox, bullet, 1.0), "head hitbox resolves player health")
	expect_near(target.get_node("Health").current_health, 40.0, 0.01, "target drops to 40 HP")
	expect(combat.apply_projectile_hit(head_hitbox, bullet, 1.0), "second hit incapacitates")
	expect_eq(target.state.status, player_state_script.LifeStatus.INCAPACITATED, "target is INCAPACITATED")
	expect(combat.apply_projectile_hit(target, bullet, 1.0), "third hit eliminates target")
	expect(fixture.players.get_player(2) == null, "eliminated player removed from PlayerRegistry")
	expect_eq(fixture.match_director.phase, fixture.match_director.Phase.COMPLETE, "match completes after eliminating enemy team")

	# Bot elimination via apply_projectile_hit
	var bot_id: int = fixture.bots.spawn_bot(Vector3(5.0, 0.0, 5.0))
	var bot: CharacterBody3D = fixture.bots.bots[bot_id]
	bdef.damage = 100.0
	expect(combat.apply_projectile_hit(bot, bullet, 1.0), "first lethal hit incapacitates bot")
	expect(combat.apply_projectile_hit(bot, bullet, 1.0), "second hit eliminates and removes bot")
	expect(not fixture.bots.bots.has(bot_id), "eliminated bot removed from BotDirector")

	# Dry weapon & projectile capacity cap checks
	shooter.weapon_controller.chambered_round = null
	expect(not combat.resolve_fire(1), "dry weapon cannot fire")
	var filler_ids: Array[int] = []
	for i in range(ps.MAX_ACTIVE_PROJECTILES):
		ps.active_projectiles[10000 + i] = {}
		filler_ids.append(10000 + i)
	expect(not combat.resolve_fire(1), "resolve_fire rejects shot at MAX_ACTIVE_PROJECTILES")
	for fid in filler_ids:
		ps.active_projectiles.erase(fid)

	# Non-Node3D collider rejected
	var non_node := RefCounted.new()
	expect(not combat.apply_projectile_hit(non_node, bullet, 1.0), "non-Node3D collider rejected")

	# Non-server guards
	use_client_peer()
	expect(not combat.fire_for_peer(1), "non-server fire_for_peer returns false")
	expect(not combat.apply_projectile_hit(shooter, bullet, 1.0), "non-server apply_projectile_hit returns false")
	combat.request_fire(1, Vector3.ZERO, 0.0, 0.0)
	combat.request_reload()
	use_server_peer()

	fixture.dispose()
	return true
