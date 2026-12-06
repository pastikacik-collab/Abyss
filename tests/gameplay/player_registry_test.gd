extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var fixture: RefCounted = world_fixture_script.create(self, false)
	var registry: Node3D = fixture.players

	expect_eq(registry.get_player_count(), 0, "starts with 0 players")
	expect(registry.spawn_player(1), "spawns peer 1")
	expect(not registry.spawn_player(1), "rejects duplicate peer 1")
	expect_eq(registry.get_player_count(), 1, "count is 1")

	var p1: CharacterBody3D = registry.get_player(1)
	expect(p1 != null, "get_player returns spawned player")
	expect_eq(p1.peer_id, 1, "peer_id set on player")
	expect_eq(p1.team_id, 0, "first slot gets team 0")

	# Fill up to MAX_PLAYERS (30)
	for id in range(2, 31):
		expect(registry.spawn_player(id), "spawns peer %d up to MAX_PLAYERS" % id)
	expect_eq(registry.get_player_count(), 30, "count reaches MAX_PLAYERS (30)")
	expect_eq(registry.get_players().size(), 30, "get_players returns 30 actors")
	expect_eq(registry.get_player(5).team_id, 1, "slot 4 (peer 5) gets team 1")

	# 31st peer rejected
	expect(not registry.spawn_player(31), "rejects spawn beyond MAX_PLAYERS")
	expect_eq(registry.get_player_count(), 30, "count remains 30")

	# Removal
	registry.remove_player(1)
	expect_eq(registry.get_player_count(), 29, "count drops to 29 after remove_player")
	expect(registry.get_player(1) == null, "removed peer no longer in lookup")
	registry.remove_player(999)
	expect_eq(registry.get_player_count(), 29, "removing unknown peer is a safe no-op")

	# Non-server guard
	use_client_peer()
	expect(not registry.spawn_player(40), "non-server cannot spawn_player")
	registry.remove_player(2)
	expect_eq(registry.get_player_count(), 29, "non-server cannot remove_player")
	use_server_peer()

	fixture.dispose()
	return true
