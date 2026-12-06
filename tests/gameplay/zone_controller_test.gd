extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")
	var fixture: RefCounted = world_fixture_script.create(self, false)
	var zone: Node = fixture.zone_controller

	# Parameter validation
	expect(not zone.start_zone(Vector3.ZERO, 0.0, 5.0, 10.0), "zero start radius rejected")
	expect(not zone.start_zone(Vector3.ZERO, 10.0, 0.0, 10.0), "zero end radius rejected")
	expect(not zone.start_zone(Vector3.ZERO, 10.0, 5.0, 0.0), "zero duration rejected")

	# Clamps final_radius <= start_radius and shrinks linearly
	expect(zone.start_zone(Vector3.ZERO, 20.0, 50.0, 10.0), "valid start_zone succeeds")
	expect_near(zone.final_radius, 20.0, 0.001, "final_radius clamps to start_radius")

	expect(zone.start_zone(Vector3.ZERO, 20.0, 10.0, 10.0), "restarting zone with valid radii succeeds")
	zone.damage_per_tick = 60.0

	fixture.players.spawn_player(1)
	fixture.players.spawn_player(2)
	fixture.match_director.start_match()
	fixture.match_director.register_player(1, 0)
	fixture.match_director.register_player(2, 1)

	var inside_player: CharacterBody3D = fixture.players.get_player(1)
	var outside_player: CharacterBody3D = fixture.players.get_player(2)
	inside_player.position = Vector3(2.0, 0.0, 0.0)
	outside_player.position = Vector3(25.0, 0.0, 0.0)

	# Halfway through shrink_duration (5s): radius is halfway from 20 -> 10 (= 15.0)
	# Tick 0.5s first: no damage yet (interval is 1.0s)
	zone._process(0.5)
	expect_near(zone.current_radius, 19.5, 0.01, "radius shrinks linearly at 0.5s")
	expect_near(outside_player.get_node("Health").current_health, 100.0, 0.01, "no damage before DAMAGE_INTERVAL")

	# Tick 0.6s -> crosses 1.0s interval: outside player takes 60 damage, inside player untouched
	zone._process(0.6)
	expect_near(inside_player.get_node("Health").current_health, 100.0, 0.01, "inside player takes no zone damage")
	expect_near(outside_player.get_node("Health").current_health, 40.0, 0.01, "outside player takes 60 zone damage")

	# Two more ticks: incapacitate then eliminate outside_player
	zone._process(1.0)
	expect_eq(outside_player.state.status, player_state_script.LifeStatus.INCAPACITATED, "second tick incapacitates outside player")
	zone._process(1.0)
	expect(fixture.players.get_player(2) == null, "third tick eliminates and removes outside player")
	expect_eq(fixture.match_director.phase, fixture.match_director.Phase.COMPLETE, "match completes after zone elimination")

	# Shrink clamps at final_radius
	zone._process(20.0)
	expect_near(zone.current_radius, 10.0, 0.001, "current_radius clamps at final_radius")

	# Non-server guard
	use_client_peer()
	expect(not zone.start_zone(Vector3.ZERO, 10.0, 5.0, 10.0), "non-server start_zone returns false")
	zone._process(1.0)
	expect_near(zone.current_radius, 10.0, 0.001, "non-server _process does not shrink zone")
	use_server_peer()

	fixture.dispose()
	return true
