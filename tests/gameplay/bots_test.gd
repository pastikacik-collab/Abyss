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
	bot.position = Vector3(5.5, 0.0, 0.0)
	bot._physics_process(0.5)
	expect_near(p1.get_node("Health").current_health, 100.0, 0.01, "no damage before 1s attack cooldown")
	bot._physics_process(0.6)
	expect_near(p1.get_node("Health").current_health, 90.0, 0.01, "bot deals 10 damage after 1s cooldown")

	# Drop p1 HP to 5 and finish off across 2 attacks (incapacitate + eliminate)
	p1.get_node("Health").current_health = 5.0
	bot._physics_process(1.1)
	expect_eq(p1.state.status, player_state_script.LifeStatus.INCAPACITATED, "bot attack incapacitates low HP player")
	bot._physics_process(1.1)
	expect(fixture.players.get_player(1) == null, "follow-up bot attack eliminates and removes player")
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
