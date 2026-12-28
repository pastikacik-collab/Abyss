extends "res://tests/test_case.gd"
## Shots over a network: checked against what the shooter saw, started where the shooter stood,
## still counted after packet loss, and never undone by an old ammo update.

var fixture: RefCounted


func run_tests() -> Variant:
	use_server_peer()
	test_late_shots_still_count()
	test_late_manual_shots()
	test_shot_log()
	test_follow_tick()
	await test_hit_marker()
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	await physics_frame
	await test_shapes_match_the_physics_engine()
	await test_rewind_hits_where_the_shooter_saw()
	await test_walls_and_teleports()
	await test_shot_origin()
	await test_refusals_and_stale_updates()
	fixture.dispose()
	return true


func make_gun(rpm: float, cycle_time: float = 0.0) -> FirearmMechanism:
	var definition := WeaponDefinition.new()
	definition.fire_rate_rpm = rpm
	definition.magazine_capacity = 100
	definition.bullet = BulletDefinition.new()
	if cycle_time > 0.0:
		definition.action = WeaponDefinition.Action.MANUAL
		definition.cycle_time = cycle_time
	var gun := FirearmMechanism.new(definition)
	gun.fill()
	return gun


func test_late_shots_still_count() -> void:
	var credit := Firearm.CLIENT_SHOT_LATE_CREDIT_MSEC
	var gun := make_gun(600.0)
	expect(not gun.fire(1000, 40, credit).is_empty(), "the first shot fires")
	for index in range(3):
		expect(not gun.fire(1320, 40, credit).is_empty(), "held up shot %d counts when all arrive at once" % index)
	expect(not gun.fire(1400, 40, credit).is_empty(), "and so does the next one, on time again")

	var spammed := make_gun(600.0)
	var shots := 0
	for now in range(1000, 6000, 5):
		if not spammed.fire(now, 40, credit).is_empty():
			shots += 1
	expect(shots >= 50 and shots <= 54, "spamming only gains the credit once: 50 shots in 5 s (got %d)" % shots)


func test_late_manual_shots() -> void:
	var gun := make_gun(600.0, 1.0)
	var credit := Firearm.CLIENT_SHOT_LATE_CREDIT_MSEC
	gun.fire(1200, 40, credit)
	gun.finish_booked_cycle(1900, 40)
	expect(gun.fire(1900, 40, credit).is_empty(), "the action is still being worked")
	gun.finish_booked_cycle(2000, 40)
	expect(not gun.fire(2000, 40, credit).is_empty(), "a shot held up 200 ms doesn't cost the one after it")
	var shots := 0
	for now in range(3000, 13000, 10):
		gun.finish_booked_cycle(now, 40)
		if not gun.fire(now, 40, credit).is_empty():
			shots += 1
	expect(shots <= 11, "working the action takes as long as ever over time (got %d in 10 s)" % shots)


func test_shot_log() -> void:
	var shot_log := ShotLog.new()
	shot_log.count_shot(7)
	shot_log.count_shot(7)
	var line := shot_log.count_refusal(7, "rifle", ShotLog.Refusal.TOO_FAST, "ping 60 ms", 1000)
	expect_eq(line, "Shot refused: too fast, peer 7, rifle (ping 60 ms; 1 of 2 shots refused)", "a refused shot is explained")
	expect_eq(shot_log.count_refusal(7, "rifle", ShotLog.Refusal.EMPTY, "", 1100), "", "a flood isn't printed")
	expect_eq(shot_log.refused[7], 2, "but counted")
	shot_log.forget_peer(7)
	expect(shot_log.sent.is_empty() and shot_log.refused.is_empty(), "a peer that left is forgotten")


func test_follow_tick() -> void:
	expect_eq(HitboxHistory.follow_tick(0.0, 500.0, 0.2), 500.0, "the first state is shown at once")
	expect_near(HitboxHistory.follow_tick(490.0, 500.0, 0.2), 492.0, 0.001, "then it follows like the position")
	expect_eq(HitboxHistory.follow_tick(100.0, 500.0, 0.2), 500.0, "after a long gap it jumps")


func test_hit_marker() -> void:
	var marker := HitMarker.new()
	root.add_child(marker)
	expect(not marker.visible, "no marker without a hit")
	marker.show_hit(true)
	marker.show_hit(false)
	expect(marker.visible and marker.is_kill, "a kill stays marked as one")
	marker._process(1.0)
	expect(not marker.visible, "it goes away")
	marker.show_hit(false)
	expect(marker.visible and not marker.is_kill, "the next hit is a plain one")
	marker.free()
	await process_frame


func spawn_bot(position: Vector3) -> CharacterBody3D:
	var bot: CharacterBody3D = fixture.bots.bots[fixture.bots.spawn_bot(position)]
	bot.set_physics_process(false)
	bot.global_position = position
	return bot


## The same rays against the same standing player, by the engine and by HitboxHistory.
func test_shapes_match_the_physics_engine() -> void:
	fixture.players.spawn_player(20)
	var target: CharacterBody3D = fixture.players.get_player(20)
	target.set_physics_process(false)
	target.global_position = Vector3(30.0, 0.0, 0.0)
	for _index in range(4):
		await physics_frame
	var actors: Array[CharacterBody3D] = [target]
	var history := HitboxHistory.new()
	history.record(1, actors)
	var random := RandomNumberGenerator.new()
	random.seed = 5
	var no_rids: Array[RID] = []
	var hits := 0
	var differences := 0
	for _index in range(2000):
		var angle := random.randf_range(0.0, TAU)
		var from := target.global_position + Vector3(cos(angle) * 3.0, random.randf_range(0.0, 3.0), sin(angle) * 3.0)
		var through := target.global_position + Vector3(random.randf_range(-0.5, 0.5), random.randf_range(0.0, 2.1), random.randf_range(-0.5, 0.5))
		var to := through + (through - from)
		var query := PhysicsRayQueryParameters3D.create(from, to)
		query.collide_with_areas = true
		var engine_hit: Dictionary = fixture.world.get_world_3d().direct_space_state.intersect_ray(query)
		var own_hit := history.intersect(from, to, 1.0, no_rids)
		if not engine_hit.is_empty():
			hits += 1
		if engine_hit.is_empty() != own_hit.is_empty():
			differences += 1
		elif not engine_hit.is_empty() and (engine_hit.position as Vector3).distance_to(own_hit.position) > 0.02:
			differences += 1
		elif not engine_hit.is_empty() and (engine_hit.normal as Vector3).dot(own_hit.normal) < 0.9:
			differences += 1
	expect(hits > 500, "the rays really hit the body (%d)" % hits)
	expect(differences <= 20, "hits agree with the physics engine, grazes aside (%d of 2000 differ)" % differences)
	target.free()


func fire_at(point: Vector3, rewind_ticks: float) -> int:
	var definition := BulletDefinition.new()
	definition.damage = 1.0
	definition.muzzle_velocity = 600.0
	definition.gravity_scale = 0.0
	definition.maximum_range = 60.0
	definition.ricochet_chance = 0.0
	var no_rids: Array[RID] = []
	var hits: Array[bool] = []
	var count := func(is_kill: bool) -> void: hits.append(is_kill)
	fixture.projectile_service.hit_confirmed.connect(count)
	fixture.projectile_service.spawn_projectile(
		1, BulletInstance.new(definition, 1), point + Vector3.BACK * 10.0, Vector3.FORWARD, no_rids, 0, 0, "", rewind_ticks
	)
	for _index in range(4):
		await physics_frame
	fixture.projectile_service.hit_confirmed.disconnect(count)
	fixture.projectile_service.active_projectiles.clear()
	return hits.size()


func test_rewind_hits_where_the_shooter_saw() -> void:
	var bot := spawn_bot(Vector3(0.0, 0.0, 0.0))
	var velocity := 7.2
	# A sprinter crossing; the shooter sees them 9 ticks (150 ms) late.
	for tick in range(20):
		bot.global_position.x = tick * velocity / 60.0
		await physics_frame
	var history: HitboxHistory = fixture.projectile_service.history
	var seen := Vector3(bot.global_position.x - 9.0 * velocity / 60.0, 1.0, 0.0)
	var keep_running := func() -> void: bot.global_position.x += velocity / 60.0
	physics_frame.connect(keep_running)
	expect_eq(await fire_at(seen, 0.0), 0, "without rewinding, a shot right on the seen body misses")
	seen = Vector3(bot.global_position.x - 9.0 * velocity / 60.0, 1.0, 0.0)
	expect_eq(await fire_at(seen, history.get_rewind(float(history.latest_tick) + 1.0 - 9.0)), 1, "rewound, it hits, and the shooter is told")
	expect_eq(await fire_at(bot.global_position + Vector3.UP, 9.0), 0, "and one where the body really is misses")
	physics_frame.disconnect(keep_running)

	expect_eq(history.get_rewind(0.0), 0.0, "an unknown view time isn't rewound")
	expect_eq(history.get_rewind(NAN), 0.0, "nor a broken one")
	expect_eq(history.get_rewind(1.0), HitboxHistory.MAX_REWIND_TICKS, "nobody can shoot further into the past than the limit")
	expect_eq(history.get_rewind(float(history.latest_tick) + 99.0), 0.0, "nor into the future")
	fixture.bots.remove_bot(bot.bot_id)
	await physics_frame


func test_walls_and_teleports() -> void:
	var bot := spawn_bot(Vector3.ZERO)
	for _index in range(12):
		await physics_frame
	var wall: StaticBody3D = fixture.add_wall(Vector3(0.0, 1.0, 3.0), Vector3(4.0, 4.0, 0.2))
	await physics_frame
	expect_eq(await fire_at(Vector3(0.0, 1.0, 0.0), 6.0), 0, "a wall stops a rewound shot too")
	wall.free()
	await physics_frame
	expect_eq(await fire_at(Vector3(0.0, 1.0, 0.0), 6.0), 1, "without it the shot hits")
	bot.global_position = Vector3(20.0, 0.0, 0.0)
	await physics_frame
	await physics_frame
	expect_eq(await fire_at(Vector3(0.0, 1.0, 0.0), 6.0), 0, "a body that teleported can't be hit where it was before")
	fixture.bots.remove_bot(bot.bot_id)
	await physics_frame


func test_shot_origin() -> void:
	fixture.players.spawn_player(10)
	var shooter: CharacterBody3D = fixture.players.get_player(10)
	shooter.set_physics_process(false)
	shooter.global_position = Vector3(0.0, 0.0, 40.0)
	for _index in range(20):
		await physics_frame
		shooter.global_position.x += 0.12
	await physics_frame
	var gun: Firearm = shooter.get_equipped_weapon()
	var here := gun.muzzle.global_position
	var earlier := here + Vector3.LEFT * 1.8
	expect_vec3_near(gun.get_client_shot_origin(shooter, earlier), earlier, 0.001, "a shot starts where its sprinting shooter was, 0.25 s ago")
	expect_vec3_near(gun.get_client_shot_origin(shooter, here + Vector3.UP * 0.8), here, 0.001, "a muzzle that is off starts from the server's")
	expect(not gun.get_client_shot_origin(shooter, here + Vector3.RIGHT * 1.8).is_finite(), "one that was never near is refused")
	var eye: Vector3 = shooter.get_eye_position()
	var claimed := here + Vector3.FORWARD * 0.4
	var wall: StaticBody3D = fixture.add_wall(Vector3(eye.x, 1.5, (here.z + claimed.z) * 0.5), Vector3(4.0, 4.0, 0.1))
	await physics_frame
	expect_vec3_near(gun.get_client_shot_origin(shooter, claimed), here, 0.001, "nobody shoots from the far side of a wall")
	wall.free()
	await physics_frame


func test_refusals_and_stale_updates() -> void:
	var shooter: CharacterBody3D = fixture.players.get_player(10)
	var gun: Firearm = shooter.get_equipped_weapon()
	var muzzle := gun.muzzle.global_position
	expect(not gun.fire_authoritatively(1, muzzle + Vector3.UP * 9.0, 0.0, 0.0), "a far muzzle is refused")
	expect_eq(gun.last_refusal, ShotLog.Refusal.MUZZLE_TOO_FAR, "and says so")
	gun.mechanism.last_shot_msec = Time.get_ticks_msec() + 1000
	gun.fire_authoritatively(2, gun.muzzle.global_position, 0.0, 0.0)
	expect_eq(gun.last_refusal, ShotLog.Refusal.TOO_FAST, "a shot too soon says so")
	gun.mechanism.last_shot_msec = -1
	expect(gun.fire_authoritatively(3, gun.muzzle.global_position, 0.0, 0.0), "a good shot fires")
	expect_eq(gun.last_refusal, ShotLog.Refusal.NONE, "with nothing to explain")
	expect(gun.reload_authoritatively(10), "it reloads")
	gun.fire_authoritatively(4, gun.muzzle.global_position, 0.0, 0.0)
	expect_eq(gun.last_refusal, ShotLog.Refusal.RELOADING, "a shot while reloading says so")
	gun.mechanism.cancel_reload()

	gun.last_client_action_id = 4
	var old_update := gun.get_ammo_snapshot()
	use_client_peer()
	gun.next_client_shot_id = 6
	gun.mechanism.chamber_next_round()
	gun.mechanism.magazine.pop_back()
	var predicted := gun.mechanism.get_round_count()
	gun.sync_client_ammo(old_update)
	expect_eq(gun.mechanism.get_round_count(), predicted, "an update from before our last shot is ignored")
	old_update["action_id"] = 5
	gun.sync_client_ammo(old_update)
	expect_eq(gun.mechanism.get_round_count(), predicted + 1, "the answer to our last shot is loaded")

	gun.mechanism.start_reload(Time.get_ticks_msec() - 300, 10)
	var due := gun.mechanism.phase_end_msec
	var reloading := gun.get_ammo_snapshot()
	reloading["action_id"] = 5
	reloading["phase_remaining_msec"] = gun.mechanism.get_reload_step_msec()
	gun.sync_client_ammo(reloading)
	expect_eq(gun.mechanism.phase_end_msec, due, "a confirmed reload keeps the time it started at")
	use_server_peer()
