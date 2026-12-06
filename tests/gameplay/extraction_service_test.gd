extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")
	var fixture: RefCounted = world_fixture_script.create(self, false)
	var extraction: Node = fixture.extraction_service

	fixture.match_director.start_match()

	# register_point validation
	expect(not extraction.register_point("", Vector3.ZERO), "empty point_id rejected")
	expect(extraction.register_point("exit_a", Vector3(0.0, 0.0, -20.0)), "valid point registered")
	expect(not extraction.register_point("exit_a", Vector3.ZERO), "duplicate point_id rejected")

	fixture.players.spawn_player(1)
	fixture.players.spawn_player(2)
	fixture.players.spawn_player(3)
	fixture.match_director.register_player(1, 0)
	fixture.match_director.register_player(2, 0)
	fixture.match_director.register_player(3, 1)

	var p1: CharacterBody3D = fixture.players.get_player(1)
	var p2: CharacterBody3D = fixture.players.get_player(2)
	var p3: CharacterBody3D = fixture.players.get_player(3)

	var started: Array[Array] = []
	var completed: Array[Array] = []
	extraction.extraction_started.connect(func(pid: int, pt: String) -> void: started.append([pid, pt]))
	extraction.extraction_completed.connect(func(pid: int, pt: String) -> void: completed.append([pid, pt]))

	# Failure guards
	expect(not extraction.request_for_peer(1, "missing_exit"), "unknown point rejected")
	expect(not extraction.request_for_peer(999, "exit_a"), "missing player rejected")

	p1.position = Vector3(0.0, 0.0, -10.0) # 10m away > 3.0m
	expect(not extraction.request_for_peer(1, "exit_a"), "out-of-range extraction rejected")

	p1.position = Vector3(0.0, 0.0, -20.0)
	p1.state.status = player_state_script.LifeStatus.INCAPACITATED
	expect(not extraction.request_for_peer(1, "exit_a"), "incapacitated player cannot extract")
	p1.state.status = player_state_script.LifeStatus.ALIVE

	# Valid start reserves point for team 0
	expect(extraction.request_for_peer(1, "exit_a"), "valid extraction starts")
	expect(not extraction.request_for_peer(1, "exit_a"), "duplicate pending extraction rejected")
	expect_eq(started.size(), 1, "extraction_started emitted")

	# Opposing team cannot use point reserved by team 0
	p3.position = Vector3(0.0, 0.0, -20.0)
	expect(not extraction.request_for_peer(3, "exit_a"), "rival team cannot share reserved point")

	# Teammate on team 0 can join same reserved point
	p2.position = Vector3(0.0, 0.0, -20.0)
	expect(extraction.request_for_peer(2, "exit_a"), "teammate can use reserved point")

	# Walking out of radius cancels p1's extraction
	p1.position = Vector3(0.0, 0.0, -5.0)
	extraction._process(1.0)
	expect(not extraction.pending.has(1), "leaving radius cancels pending extraction")
	expect(extraction.pending.has(2), "p2 remains in extraction countdown")

	# Completing countdown marks point used, removes player, updates MatchDirector
	extraction._process(4.5)
	expect_eq(completed.size(), 1, "extraction_completed emitted after 5s")
	expect(extraction.points["exit_a"].used, "point marked used after completion")
	expect(fixture.players.get_player(2) == null, "extracted player removed from registry")
	expect(not extraction.request_for_peer(1, "exit_a"), "cannot reuse a used extraction point")

	# Non-server guards
	use_client_peer()
	expect(not extraction.register_point("exit_b", Vector3.ZERO), "non-server register_point returns false")
	expect(not extraction.request_for_peer(1, "exit_a"), "non-server request_for_peer returns false")
	extraction.request_extraction("exit_a")
	extraction._process(1.0)
	use_server_peer()

	fixture.dispose()
	return true
