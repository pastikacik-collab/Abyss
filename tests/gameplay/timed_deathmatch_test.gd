extends "res://tests/test_case.gd"
## Timed Deathmatch: start countdown, instant respawns in the team's zone, team kill scores,
## the clock deciding the winner, and team moves that apply at once.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
func record_player_elimination(_killer_peer_id: int, _eliminated_peer_id: int) -> void:
	pass
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(peer_id: int) -> String:
	return "Player%d" % peer_id
"""


func run_tests() -> Variant:
	await test_settings()
	await test_match_flow()
	await test_draw_and_team_moves()
	return true


func create_fixture() -> RefCounted:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	add_zone(fixture.world, "RedSpawn", Team.Id.RED, Vector3(0.0, 0.0, -30.0))
	add_zone(fixture.world, "BlueSpawn", Team.Id.BLUE, Vector3(0.0, 0.0, 30.0))
	return fixture


func add_zone(world: Node3D, zone_name: String, team: Team.Id, center: Vector3) -> void:
	var zone := SpawnZone.new()
	zone.name = zone_name
	zone.team = team
	zone.size = Vector3(12.0, 3.0, 6.0)
	zone.position = center
	for index in range(3):
		var marker := Marker3D.new()
		marker.name = "Spawn%d" % index
		marker.position = Vector3(-2.0 + 2.0 * index, 1.15, 0.0)
		zone.add_child(marker)
	world.add_child(zone)


func start_timed(fixture: RefCounted, peer_ids: Array[int]) -> TimedDeathmatchMode:
	var director: MatchDirector = fixture.match_director
	director.set_mode(MatchSettings.Mode.TIMED_DEATHMATCH)
	director.settings.freeze_seconds = 5
	director.settings.match_minutes = 3
	director.start_match()
	for peer_id in peer_ids:
		director.on_player_joined(peer_id)
	return director.mode as TimedDeathmatchMode


func kill(fixture: RefCounted, peer_id: int, killer_peer_id: int) -> void:
	var director: MatchDirector = fixture.match_director
	director.eliminate_player(peer_id)
	fixture.players.eliminate_player(peer_id, killer_peer_id)
	director.record_kill(killer_peer_id, peer_id, director.get_kill_credit(killer_peer_id, peer_id))


func is_in_zone(fixture: RefCounted, peer_id: int, zone_name: String) -> bool:
	var player: CharacterBody3D = fixture.players.get_player(peer_id)
	var zone: SpawnZone = fixture.world.get_node(zone_name)
	return player != null and zone.contains_point(player.global_position)


func test_settings() -> void:
	var settings := MatchSettings.from_dict({"mode": MatchSettings.Mode.TIMED_DEATHMATCH, "match_minutes": 500})
	expect_eq(settings.mode, MatchSettings.Mode.TIMED_DEATHMATCH, "the mode survives the round trip")
	expect_eq(settings.match_minutes, 60, "the match time is clamped")
	expect_eq(MatchSettings.from_dict(settings.to_dict()).match_minutes, 60, "and travels in the dictionary")
	expect_eq(MatchSettings.mode_from_args(PackedStringArray(["--mode=timed"]), MatchSettings.Mode.SANDBOX), MatchSettings.Mode.TIMED_DEATHMATCH, "--mode=timed picks it")
	expect(MatchSettings.is_team_mode(MatchSettings.Mode.TIMED_DEATHMATCH), "it is a team mode")
	expect(MatchDirector.create_mode(MatchSettings.Mode.TIMED_DEATHMATCH) is TimedDeathmatchMode, "the director builds it")


func test_match_flow() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var timed := start_timed(fixture, [10])
	expect_eq(timed.round_phase, TeamDeathmatchMode.RoundPhase.WARMUP, "one player: warmup")
	director.on_player_joined(11)
	director.on_player_joined(12)
	director.on_player_joined(13)
	expect_eq(timed.round_phase, TeamDeathmatchMode.RoundPhase.FREEZE, "both teams: the start countdown")
	expect(fixture.players.get_player(10).state.actions_locked, "the countdown locks everyone")
	expect(is_in_zone(fixture, 11, "BlueSpawn"), "Blue starts in its zone")

	timed.tick(timed.phase_ends_msec)
	expect_eq(timed.round_phase, TeamDeathmatchMode.RoundPhase.LIVE, "then the match is live")
	expect(not fixture.players.get_player(10).state.actions_locked, "and everyone can move")
	var match_msec := timed.phase_ends_msec - Time.get_ticks_msec()
	expect(match_msec > 179000 and match_msec <= 180000, "the clock runs for the match time")
	expect(bool(director.match_state.get("instant_respawn", false)), "clients know respawns are instant")
	expect_eq(int(director.match_state.get("match_minutes", 0)), 3, "and how long the match is")

	kill(fixture, 11, 10)
	expect_eq(timed.team_scores[Team.Id.RED], 1, "a kill scores for the killer's team")
	expect_eq(timed.round_phase, TeamDeathmatchMode.RoundPhase.LIVE, "a wiped-out moment ends nothing")
	expect(fixture.players.get_player(11) == null, "the dead player has no body yet")
	var respawn_msec: int = timed.pending_respawns.get(11, 0)
	expect(respawn_msec - Time.get_ticks_msec() <= TimedDeathmatchMode.RESPAWN_DELAY_MSEC, "the respawn is due almost at once")
	await create_timer(0.35).timeout
	timed.tick(respawn_msec)
	var respawned: CharacterBody3D = fixture.players.get_player(11)
	expect(respawned != null, "the dead player comes straight back")
	expect(is_in_zone(fixture, 11, "BlueSpawn"), "in their team's zone")
	expect(not respawned.state.actions_locked, "ready to fight")
	expect(director.player_teams.get(11) == Team.Id.BLUE, "and back in play")

	kill(fixture, 10, 11)
	kill(fixture, 12, 11)
	expect_eq(timed.team_scores[Team.Id.BLUE], 2, "Blue's kills add up")
	kill(fixture, 13, 11)
	expect_eq(timed.team_scores[Team.Id.BLUE], 1, "a team kill takes one away")
	expect_eq(int((director.match_state.scores as Array)[1]), 1, "clients see the score")

	timed.tick(timed.phase_ends_msec)
	expect_eq(timed.round_phase, TeamDeathmatchMode.RoundPhase.MATCH_END, "time up ends the match")
	expect_eq(timed.match_winner, Team.Id.NONE, "1 : 1 is a draw")
	expect_eq(director.phase, MatchDirector.Phase.COMPLETE, "the director is told")
	kill(fixture, 11, 12)
	expect_eq(timed.team_scores[Team.Id.RED], 1, "kills after the match don't score")
	await create_timer(0.35).timeout
	timed.tick(Time.get_ticks_msec() + 1000)
	expect(fixture.players.get_player(11) == null, "nobody respawns after the match")
	fixture.dispose()


func test_draw_and_team_moves() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var timed := start_timed(fixture, [10, 11, 12])
	timed.tick(timed.phase_ends_msec)
	director.on_player_joined(13)
	expect(fixture.players.get_player(13) != null, "a late joiner plays at once")
	expect(not fixture.players.get_player(13).state.actions_locked, "unlocked")
	expect(is_in_zone(fixture, 13, "BlueSpawn"), "on the smaller team")

	expect(director.set_player_team(12, Team.Id.BLUE), "the admin moves a player mid-match")
	expect_eq(timed.get_team_for_player(12), Team.Id.BLUE, "the move applies at once")
	expect(is_in_zone(fixture, 12, "BlueSpawn"), "and they respawn with the new team")
	expect_eq(fixture.players.get_player(12).player_color, Team.BLUE_COLOR, "in its colour")
	expect(director.set_player_team(13, Team.Id.NONE), "the admin moves a player to spectate")
	expect(fixture.players.get_player(13) == null, "spectators have no body")

	kill(fixture, 11, 10)
	kill(fixture, 12, 10)
	timed.tick(timed.phase_ends_msec)
	expect_eq(timed.match_winner, Team.Id.RED, "the team with more kills wins")
	fixture.dispose()
