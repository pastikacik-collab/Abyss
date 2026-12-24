extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")
	var fixture: RefCounted = world_fixture_script.create(self, true)
	await physics_frame

	var bot_director: Node = fixture.bots
	var b1_id: int = bot_director.spawn_bot(Vector3(10.0, 0.0, 0.0))
	var b2_id: int = bot_director.spawn_bot(Vector3(-10.0, 0.0, 0.0))
	expect_eq(b1_id, 1, "first bot id should be 1")
	expect_eq(b2_id, 2, "second bot id should be 2")

	var bot: CharacterBody3D = bot_director.bots[b1_id]
	expect(bot.is_in_group("bots"), "bot adds itself to bots group")
	expect_eq(bot.get_node("State").peer_id, -1, "bot peer_id is negative bot_id")
	expect_eq(bot.get_node("State").team_id, -1, "bot team_id is -1")

	# No players -> nearest_player returns null, velocity stays zero
	expect(bot.nearest_player() == null, "nearest_player returns null with no players")
	bot._physics_process(0.1)
	expect_near(bot.velocity.x, 0.0, 0.001, "bot x velocity zeroed when idle")

	# Spawn two players, verify nearest_player picks closer one and bot chases
	fixture.match_director.start_match()
	fixture.players.spawn_player(1)
	fixture.players.spawn_player(2)
	fixture.match_director.register_player(1, 0)
	fixture.match_director.register_player(2, 1)
	var p1: CharacterBody3D = fixture.players.get_player(1)
	var p2: CharacterBody3D = fixture.players.get_player(2)
	p1.position = Vector3(5.0, 0.0, 0.0)
	p2.position = Vector3(-20.0, 0.0, 0.0)
	expect_eq(bot.nearest_player(), p1, "nearest_player selects closer player p1")

	bot._physics_process(0.1)
	expect(bot.velocity.x < 0.0, "bot at x=10 moves toward p1 at x=5")

	# Move bot within ATTACK_DISTANCE (1.5m) of p1 and verify melee damage & elimination
	var p1_health := p1.get_node("Health") as HealthComponent
	bot.position = Vector3(5.5, 0.0, 0.0)
	bot._physics_process(0.5)
	expect_near(p1_health.current_health, p1_health.maximum_health, 0.01, "no damage before 1s attack cooldown")
	bot._physics_process(0.6)
	expect_near(p1_health.current_health, p1_health.maximum_health - 10.0, 0.01, "bot deals 10 damage after 1s cooldown")

	# Empty the head to 1 HP: the next attack's share of 2.5 kills
	p1_health.body_part_health["head"] = 1.0
	bot._physics_process(1.1)
	expect(fixture.players.get_player(1) == null, "a lethal bot attack eliminates and removes the player")
	expect_eq(fixture.match_director.phase, fixture.match_director.Phase.COMPLETE, "match completes after bot eliminates p1")

	# Remove bots
	bot_director.remove_bot(b1_id)
	expect(not bot_director.bots.has(b1_id), "remove_bot erases bot from map")
	bot_director.remove_bot(999)

	# Airborne bot gravity
	var air_bot: CharacterBody3D = bot_director.bots[b2_id]
	air_bot.position = Vector3(-10.0, 10.0, 0.0)
	fixture.players.spawn_player(3)
	air_bot._physics_process(0.1)
	expect(air_bot.velocity.y < 0.0, "airborne bot accelerates downward with gravity")

	# Ground raised over the spawn point: the bot starts on top of it, not under it
	var ground := StaticBody3D.new()
	var ground_shape := CollisionShape3D.new()
	var ground_box := BoxShape3D.new()
	ground_box.size = Vector3(10.0, 1.0, 10.0)
	ground_shape.shape = ground_box
	ground.add_child(ground_shape)
	ground.position = Vector3(40.0, 0.2, 40.0)
	fixture.world.add_child(ground)
	await physics_frame
	await physics_frame
	var first_id: int = bot_director.spawn_bot(Vector3(40.0, 0.0, 40.0))
	var first_bot: CharacterBody3D = bot_director.bots[first_id]
	expect_near(first_bot.global_position.y, 0.7 + BotDirector.GROUND_CLEARANCE, 0.01, "a bot spawns on ground that covers its spawn point")
	await physics_frame
	var second_id: int = bot_director.spawn_bot(Vector3(40.0, 0.0, 40.0))
	var second_bot: CharacterBody3D = bot_director.bots[second_id]
	expect(second_bot.global_position.distance_to(first_bot.global_position) > 1.0, "a second bot gets its own spot")
	expect_near(second_bot.global_position.y, 0.7 + BotDirector.GROUND_CLEARANCE, 0.01, "also on the ground")
	bot_director.remove_bot(first_id)
	bot_director.remove_bot(second_id)

	# Non-server interpolation & guards
	use_client_peer()
	expect_eq(bot_director.spawn_bot(Vector3.ZERO), -1, "non-server spawn_bot returns -1")
	bot_director.remove_bot(b2_id)
	expect(bot_director.bots.has(b2_id), "non-server remove_bot does nothing")
	air_bot.replicate_state(Vector3(1.0, 2.0, 3.0), 1.2)
	expect_vec3_near(air_bot.target_position, Vector3(1.0, 2.0, 3.0), 0.001, "client stores replicated bot position")
	air_bot._physics_process(0.05)
	use_server_peer()

	fixture.dispose()
	return true
