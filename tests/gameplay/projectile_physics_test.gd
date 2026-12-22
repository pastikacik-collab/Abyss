extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var projectile_service_script: GDScript = load("res://scripts/weapons/projectile_service.gd")
	var bullet_definition_script: GDScript = load("res://scripts/weapons/bullet_definition.gd")
	var bullet_instance_script: GDScript = load("res://scripts/weapons/bullet_instance.gd")
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")

	# Pure physics helpers
	var falling_velocity: Vector3 = projectile_service_script.apply_gravity(Vector3.ZERO, 1.0, 1.0)
	expect_vec3_near(falling_velocity, Vector3(0.0, -9.81, 0.0), 0.001, "gravity over 1s should be -9.81")

	var zero_grav_velocity: Vector3 = projectile_service_script.apply_gravity(Vector3(10.0, 0.0, 0.0), 0.0, 2.0)
	expect_vec3_near(zero_grav_velocity, Vector3(10.0, 0.0, 0.0), 0.001, "zero gravity scale keeps velocity constant")

	var reflected_velocity: Vector3 = projectile_service_script.calculate_ricochet_velocity(
		Vector3(1.0, -2.0, 0.0),
		Vector3.UP,
		0.5
	)
	expect_vec3_near(reflected_velocity, Vector3(0.5, 1.0, 0.0), 0.001, "ricochet velocity should reflect and scale")

	var clamped_ricochet: Vector3 = projectile_service_script.calculate_ricochet_velocity(
		Vector3(1.0, -2.0, 0.0),
		Vector3.UP,
		-2.0
	)
	expect_vec3_near(clamped_ricochet, Vector3.ZERO, 0.001, "negative retention clamps to zero")

	# Simulation + raycast + ricochet + visuals + whizz integration
	var fixture: RefCounted = world_fixture_script.create(self, false)
	var ps: Node3D = fixture.projectile_service

	var bullet_def: Resource = bullet_definition_script.new()
	bullet_def.damage = 40.0
	bullet_def.muzzle_velocity = 100.0
	bullet_def.maximum_range = 50.0
	bullet_def.gravity_scale = 0.0
	bullet_def.ricochet_chance = 1.0
	bullet_def.maximum_ricochets = 1
	bullet_def.ricochet_speed_retention = 0.7
	bullet_def.ricochet_damage_retention = 0.5
	var bullet: RefCounted = bullet_instance_script.new(bullet_def, 1)

	# Validation failures on spawn_projectile
	var empty_rids: Array[RID] = []
	expect_eq(ps.spawn_projectile(1, null, Vector3.ZERO, Vector3.FORWARD, empty_rids), -1, "null bullet rejected")
	expect_eq(ps.spawn_projectile(1, bullet, Vector3(NAN, 0.0, 0.0), Vector3.FORWARD, empty_rids), -1, "NaN origin rejected")
	expect_eq(ps.spawn_projectile(1, bullet, Vector3.ZERO, Vector3.ZERO, empty_rids), -1, "zero direction rejected")

	# Expiration at maximum_range with no obstacles
	var far_def: Resource = bullet_definition_script.new()
	far_def.muzzle_velocity = 50.0
	far_def.maximum_range = 10.0
	var far_bullet: RefCounted = bullet_instance_script.new(far_def, 2)
	var far_id: int = ps.spawn_projectile(1, far_bullet, Vector3(0.0, 10.0, 0.0), Vector3.FORWARD, empty_rids)
	expect(far_id > 0, "valid projectile should spawn")
	ps.simulate_projectiles(0.25)
	expect(not ps.active_projectiles.has(far_id), "projectile exceeding maximum_range should expire")

	# Direct hit on target dummy damages health & emits projectile_impact
	var impacts: Array[Vector3] = []
	ps.projectile_impact.connect(func(_id: int, pos: Vector3) -> void:
		impacts.append(pos)
	)
	var dummy: CharacterBody3D = fixture.add_target_dummy(Vector3(0.0, 0.0, -10.0), false, true)
	await physics_frame
	var hit_id: int = ps.spawn_projectile(1, bullet, Vector3(0.0, 1.0, -5.0), Vector3.FORWARD, empty_rids)
	expect(hit_id > 0, "projectile aimed at dummy should spawn")
	ps.simulate_projectiles(0.1)
	expect_near(dummy.get_node("Health").current_health, dummy.get_node("Health").maximum_health - 40.0, 0.01, "dummy should take 40 damage")
	expect_eq(impacts.size(), 1, "projectile_impact should emit on target hit")
	expect(not ps.active_projectiles.has(hit_id), "impacted projectile should be removed")

	# Shallow grazing ricochet off floor plate
	fixture.add_wall(Vector3(0.0, -0.5, -25.0), Vector3(20.0, 1.0, 20.0))
	await physics_frame
	var graze_dir := Vector3(0.0, -0.15, -1.0).normalized()
	var ric_id: int = ps.spawn_projectile(1, bullet, Vector3(0.0, 0.2, -20.0), graze_dir, empty_rids)
	expect(ric_id > 0, "ricochet test projectile should spawn")
	ps.simulate_projectiles(0.05)
	expect(ps.active_projectiles.has(ric_id), "grazing shot should ricochet and stay active")
	if ps.active_projectiles.has(ric_id):
		var state: Dictionary = ps.active_projectiles[ric_id]
		expect_eq(int(state.ricochets), 1, "ricochet counter should increment to 1")
		expect_near(float(state.damage_scale), 0.5, 0.001, "damage_scale should drop by ricochet_damage_retention")
		expect(state.velocity.y > 0.0, "ricocheted projectile should bounce upward")
	ps.remove_projectile(ric_id)

	# Predicted visual confirm / reject / whizz lifecycle
	fixture.players.spawn_player(1)
	var local_player: CharacterBody3D = fixture.players.get_player(1)
	local_player.position = Vector3.ZERO
	var whizzes: Array[float] = []
	ps.bullet_whizzed.connect(func(_id: int, _pos: Vector3, spd: float) -> void:
		whizzes.append(spd)
	)

	ps.create_predicted_projectile_visual(77, 1, Vector3.ZERO, Vector3(0.0, 0.0, -40.0), 0.0, 20.0)
	expect(ps.predicted_visuals_by_shot.has(ps.get_prediction_key(77)), "predicted visual should be tracked")
	expect(ps.confirm_predicted_projectile_visual(77, 500, 1, Vector3(0.0, 0.0, -50.0), 0.0, 20.0), "confirm should remap id")
	expect(ps.projectile_visuals.has(500), "confirmed visual should exist under server id")
	ps.update_projectile_visuals(0.1)
	expect_eq(whizzes.size(), 0, "owner's own projectile should not trigger bullet whizz")

	# Non-owner projectile passing within WHIZZ_DISTANCE triggers whizz once
	ps.create_projectile_visual(501, 2, Vector3(1.0, 0.0, 5.0), Vector3(0.0, 0.0, -100.0), 0.0, 30.0)
	ps.update_projectile_visuals(0.1)
	expect_eq(whizzes.size(), 1, "enemy projectile passing within 2m should emit bullet_whizzed")
	ps.update_projectile_visuals(0.05)
	expect_eq(whizzes.size(), 1, "bullet_whizzed should only emit once per pass")

	# Reject predicted shot removes visual
	ps.create_predicted_projectile_visual(88, 1, Vector3.ZERO, Vector3(0.0, 0.0, -40.0), 0.0, 20.0)
	ps.reject_predicted_projectile_visual(88)
	expect(ps.predicted_visuals_by_shot.is_empty(), "rejected shot should be removed from predicted map")

	# Steep wall hit with no ricochet & zero ricochet_chance
	var no_ric_def: Resource = bullet_definition_script.new()
	no_ric_def.muzzle_velocity = 100.0
	no_ric_def.maximum_range = 40.0
	no_ric_def.ricochet_chance = 0.0
	no_ric_def.maximum_ricochets = 2
	var no_ric_bullet: RefCounted = bullet_instance_script.new(no_ric_def, 3)
	fixture.add_wall(Vector3(0.0, 2.0, -40.0), Vector3(10.0, 10.0, 1.0))
	await physics_frame
	var wall_id: int = ps.spawn_projectile(1, no_ric_bullet, Vector3(0.0, 2.0, -35.0), Vector3.FORWARD, empty_rids)
	ps.simulate_projectiles(0.1)
	expect(not ps.active_projectiles.has(wall_id), "perpendicular wall hit stops projectile")

	# can_ricochet guard when maximum_ricochets already reached
	expect(not ps.can_ricochet({"ricochets": 1, "bullet": bullet}, Vector3(0.0, -0.1, -1.0), Vector3.UP), "max ricochets reached returns false")
	expect(not ps.can_ricochet({"ricochets": 0, "bullet": no_ric_bullet}, Vector3(0.0, -0.1, -1.0), Vector3.UP), "zero ricochet_chance returns false")

	# Whizz audio picks one of the preloaded whizz sounds & client RPC handlers
	var audio_before := ps.find_children("*", "AudioStreamPlayer3D", false, false).size()
	ps.play_bullet_whizz(Vector3.ZERO)
	var whizz_players := ps.find_children("*", "AudioStreamPlayer3D", false, false)
	expect_eq(whizz_players.size(), audio_before + 1, "play_bullet_whizz adds one AudioStreamPlayer3D")
	if whizz_players.size() > audio_before:
		var whizz_stream: AudioStream = (whizz_players[whizz_players.size() - 1] as AudioStreamPlayer3D).stream
		expect(ps.BULLET_WHIZZ_STREAMS.has(whizz_stream), "whizz uses one of the preloaded whizz sounds")

	use_client_peer()
	ps.projectile_fired(900, 2, Vector3.ZERO, Vector3(0.0, 0.0, -20.0), 0.0, 50.0, 0)
	expect(ps.projectile_visuals.has(900), "client projectile_fired creates visual")
	ps.projectile_ricocheted(900, Vector3(0.0, 0.0, -5.0), Vector3(0.0, 5.0, -15.0))
	expect_vec3_near(ps.projectile_visuals[900].position, Vector3(0.0, 0.0, -5.0), 0.001, "client ricochet updates visual position")
	ps.projectile_impacted(900, Vector3(0.0, 0.0, -10.0))
	expect(not ps.projectile_visuals.has(900), "client projectile_impacted removes visual")

	ps.projectile_fired(901, 2, Vector3.ZERO, Vector3(0.0, 0.0, -20.0), 0.0, 50.0, 0)
	ps.projectile_expired(901)
	expect(not ps.projectile_visuals.has(901), "client projectile_expired removes visual")

	ps.create_predicted_projectile_visual(91, 1, Vector3.ZERO, Vector3(0.0, 0.0, -20.0), 0.0, 50.0)
	ps.reject_client_shot(91)
	expect(not ps.predicted_visuals_by_shot.has(ps.get_prediction_key(91)), "client reject_client_shot removes predicted visual")
	# A shotgun shot predicts one tracer per pellet; rejecting the shot removes them all.
	for pellet in range(8):
		ps.create_predicted_projectile_visual(92, 1, Vector3.ZERO, Vector3(0.0, 0.0, -20.0), 0.0, 50.0, pellet)
	expect_eq(ps.predicted_visuals_by_shot.size(), 8, "each pellet gets its own predicted tracer")
	ps.projectile_fired(950, ps.multiplayer.get_unique_id(), Vector3.ZERO, Vector3(0.0, 0.0, -20.0), 0.0, 50.0, 92, 3)
	expect(ps.projectile_visuals.has(950) and not ps.predicted_visuals_by_shot.has(ps.get_prediction_key(92, 3)),
		"the server's pellet 3 takes over predicted pellet 3")
	ps.reject_client_shot(92)
	expect(ps.predicted_visuals_by_shot.is_empty(), "rejecting the shot removes its other 7 pellets")
	expect_eq(ps.get_prediction_key(5, ps.MAX_PELLETS_PER_SHOT), 0, "a pellet index past the limit has no key")
	use_server_peer()

	await test_fragments_expire_at_range(ps)

	fixture.dispose()
	return true


## Grenade fragments (short range) used to hang in mid-air for good: the last steps were clamped
## to the remaining range, shrank below float precision and never added up to the full range.
func test_fragments_expire_at_range(ps: Node3D) -> void:
	var service_script: GDScript = load("res://scripts/weapons/projectile_service.gd")
	expect(service_script.is_range_spent(14.9995, 15.0), "a hair short of the range counts as spent")
	expect(not service_script.is_range_spent(14.9, 15.0), "10 cm short of the range is still flying")
	var shrapnel: Resource = load("res://resources/weapons/shrapnel.tres")
	var origin := Vector3(-12.3, 40.0, 2.7)
	var ids: Array[int] = ps.spawn_fragment_burst(1, shrapnel, origin, 30, 1234)
	expect_eq(ids.size(), 30, "the burst spawns every fragment")
	for _frame in range(120):
		ps.simulate_projectiles(1.0 / 60.0)
	var left := 0
	for id in ids:
		if ps.active_projectiles.has(id):
			left += 1
	expect_eq(left, 0, "every fragment expires at its range instead of hanging in the air")

	# The client-side visuals follow the same rule.
	ps.create_fragment_burst_visuals(5000, 30, 1, origin, 1234, shrapnel.muzzle_velocity,
		shrapnel.gravity_scale, shrapnel.maximum_range)
	for _frame in range(120):
		ps.update_projectile_visuals(1.0 / 60.0)
	var visuals_left := 0
	for index in range(30):
		if ps.projectile_visuals.has(5000 + index):
			visuals_left += 1
	expect_eq(visuals_left, 0, "fragment visuals disappear at their range instead of freezing")
