extends "res://tests/test_case.gd"
## Team Deathmatch rounds: spawn zones, freeze time, round results, match end, half time,
## late joiners, team moves and balancing.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(peer_id: int) -> String:
	return "Player%d" % peer_id
"""

const RED_ZONE_CENTER := Vector3(0.0, 0.0, -30.0)
const BLUE_ZONE_CENTER := Vector3(0.0, 0.0, 30.0)


func run_tests() -> Variant:
	await test_spawn_zone()
	await test_warmup_and_round_flow()
	await test_time_out_and_draws()
	await test_match_end_and_half_time()
	await test_joining_leaving_and_team_moves()
	return true


func create_fixture() -> RefCounted:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	add_zone(fixture.world, "RedSpawn", Team.Id.RED, RED_ZONE_CENTER)
	add_zone(fixture.world, "BlueSpawn", Team.Id.BLUE, BLUE_ZONE_CENTER)
	return fixture


func add_zone(world: Node3D, zone_name: String, team: Team.Id, center: Vector3) -> SpawnZone:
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
	return zone


## A Team Deathmatch with peers joined in order (Red, Blue, Red, Blue, ...).
func start_tdm(fixture: RefCounted, peer_ids: Array[int]) -> TeamDeathmatchMode:
	var director: MatchDirector = fixture.match_director
	director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH)
	director.settings.freeze_seconds = 10
	director.settings.round_seconds = 115
	director.start_match()
	for peer_id in peer_ids:
		director.on_player_joined(peer_id)
	return director.mode as TeamDeathmatchMode


func kill(fixture: RefCounted, peer_id: int) -> void:
	fixture.match_director.eliminate_player(peer_id)
	fixture.players.eliminate_player(peer_id)


func is_in_zone(fixture: RefCounted, peer_id: int, zone_name: String) -> bool:
	var player: CharacterBody3D = fixture.players.get_player(peer_id)
	var zone: SpawnZone = fixture.world.get_node(zone_name)
	return player != null and zone.contains_point(player.global_position)


func test_spawn_zone() -> void:
	var fixture := create_fixture()
	var zone: SpawnZone = fixture.world.get_node("RedSpawn")
	expect(zone.is_in_group(SpawnZone.GROUP), "spawn zones join their group")
	expect_eq(zone.get_spawn_markers().size(), 3, "the zone finds its three markers")
	var positions := zone.get_spawn_positions(6)
	expect_eq(positions.size(), 6, "the zone gives as many points as asked for")
	var distinct: Dictionary = {}
	for point in positions:
		distinct[point] = true
		expect(zone.contains_point(point), "spawn point %s is inside the zone" % str(point))
	expect_eq(distinct.size(), 6, "the points do not repeat")
	var marker_points: Array = zone.get_spawn_markers().map(func(marker: Marker3D) -> Vector3: return marker.global_position)
	for index in range(3):
		expect(marker_points.has(positions[index]), "the first points are the markers")
	expect(not zone.contains_point(BLUE_ZONE_CENTER), "the other zone's centre is outside")
	expect_eq(zone.get_spawn_positions(0).size(), 0, "zero points asked, zero given")
	fixture.dispose()


func test_warmup_and_round_flow() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var states: Array[Dictionary] = []
	director.match_state_changed.connect(func(state: Dictionary) -> void: states.append(state))
	var tdm := start_tdm(fixture, [10])
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.WARMUP, "one player: warmup")
	expect(is_in_zone(fixture, 10, "RedSpawn"), "the warmup player walks around from the Red zone")
	expect(not fixture.players.get_player(10).state.actions_locked, "warmup players can move")
	expect_eq(int(states.back().get("round_phase", -1)), TeamDeathmatchMode.RoundPhase.WARMUP, "clients hear about the warmup")

	director.on_player_joined(11)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.FREEZE, "a player on each team starts round 1")
	expect_eq(tdm.round_number, 1, "round 1")
	expect(is_in_zone(fixture, 10, "RedSpawn"), "Red starts in the Red zone")
	expect(is_in_zone(fixture, 11, "BlueSpawn"), "Blue starts in the Blue zone")
	var red_player: CharacterBody3D = fixture.players.get_player(10)
	var blue_player: CharacterBody3D = fixture.players.get_player(11)
	expect(red_player.state.actions_locked and blue_player.state.actions_locked, "freeze time locks everyone")
	expect(not red_player.state.is_active(), "a locked player cannot fire or throw")
	expect_eq(red_player.player_color, Team.RED_COLOR, "the Red player is red")
	expect_eq(blue_player.player_color, Team.BLUE_COLOR, "the Blue player is blue")
	var state: Dictionary = states.back()
	expect_eq(int(state.round_phase), TeamDeathmatchMode.RoundPhase.FREEZE, "clients hear the freeze time")
	expect_near(float(state.seconds_left), 10.0, 0.5, "with the freeze seconds left")
	expect_eq(int((state.roster as Dictionary)[11]), Team.Id.BLUE, "the state carries the teams")

	# The freeze lock stops movement on the server.
	red_player.move_input = Vector2(0.0, -1.0)
	var before := red_player.global_position
	red_player.simulate_server_movement(0.1)
	expect_near(Vector2(red_player.global_position.x - before.x, red_player.global_position.z - before.z).length(), 0.0, 0.001, "a frozen player does not move")

	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.LIVE, "freeze time ends")
	expect(not red_player.state.actions_locked, "players can move once the round is live")
	expect(red_player.state.is_active(), "and fire")

	kill(fixture, 11)
	await process_frame
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.ROUND_END, "wiping out Blue ends the round")
	expect_eq(tdm.round_winner, Team.Id.RED, "Red wins the round")
	expect_eq(tdm.team_scores[Team.Id.RED], 1, "Red has one round")
	expect_eq(int(states.back().round_winner), Team.Id.RED, "clients hear who won")

	await create_timer(0.35).timeout
	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.FREEZE, "the next round starts after the round end delay")
	expect_eq(tdm.round_number, 2, "round 2")
	expect(fixture.players.get_player(11) != null, "the dead Blue player is back for the new round")
	expect(is_in_zone(fixture, 11, "BlueSpawn"), "back in the Blue zone")
	expect_eq(director.player_teams.size(), 2, "both players are in play again")
	fixture.dispose()


func test_time_out_and_draws() -> void:
	var fixture := create_fixture()
	var tdm := start_tdm(fixture, [10, 11, 12, 13, 14])
	expect_eq(tdm.get_team_member_count(Team.Id.RED), 3, "three Red")
	expect_eq(tdm.get_team_member_count(Team.Id.BLUE), 2, "two Blue")
	tdm.tick(tdm.phase_ends_msec)
	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.ROUND_END, "the round timer runs out")
	expect_eq(tdm.round_winner, Team.Id.RED, "more players alive (3 to 2): Red wins")

	await create_timer(0.35).timeout
	tdm.tick(tdm.phase_ends_msec)
	tdm.tick(tdm.phase_ends_msec)
	kill(fixture, 10)
	await process_frame
	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_winner, Team.Id.NONE, "equal players alive (2 to 2): a draw")
	expect_eq(tdm.team_scores[Team.Id.RED] + tdm.team_scores[Team.Id.BLUE], 1, "nobody scores for a draw")

	await create_timer(0.35).timeout
	tdm.tick(tdm.phase_ends_msec)
	tdm.tick(tdm.phase_ends_msec)
	for peer_id in [10, 11, 12, 13, 14]:
		kill(fixture, peer_id)
	await process_frame
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.ROUND_END, "everyone died")
	expect_eq(tdm.round_winner, Team.Id.NONE, "both teams wiped out at once: a draw")
	fixture.dispose()


func test_match_end_and_half_time() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var results: Array = []
	director.match_finished.connect(func(winner: int, reason: String) -> void: results.append([winner, reason]))
	director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH)
	director.settings.rounds_to_win = 3
	director.settings.round_limit = 5
	var tdm := start_tdm(fixture, [10, 11])
	var red_zone: SpawnZone = fixture.world.get_node("RedSpawn")

	# Round 1: Red wins.
	tdm.tick(tdm.phase_ends_msec)
	kill(fixture, 11)
	await process_frame
	expect(not tdm.half_time, "round 1 of 5 is not half time")
	await create_timer(0.35).timeout
	tdm.tick(tdm.phase_ends_msec)
	# Round 2: Red wins again; 5 / 2 = round 2 ends the first half.
	tdm.tick(tdm.phase_ends_msec)
	kill(fixture, 11)
	await process_frame
	expect(tdm.half_time, "round 2 of 5 ends the first half")
	expect_eq(int(director.match_state.get("half_time", false)), 1, "clients hear it is half time")
	await create_timer(0.35).timeout
	tdm.tick(tdm.phase_ends_msec)
	expect(tdm.sides_swapped, "sides swap for round 3")
	expect_eq(tdm.get_spawn_zone(Team.Id.BLUE), red_zone, "Blue now spawns in the Red zone")
	expect(is_in_zone(fixture, 11, "RedSpawn"), "the Blue player starts in the Red zone")
	expect(is_in_zone(fixture, 10, "BlueSpawn"), "the Red player starts in the Blue zone")

	# Round 3: Red reaches three and wins the match.
	tdm.tick(tdm.phase_ends_msec)
	kill(fixture, 11)
	await process_frame
	expect(tdm.match_decided, "three rounds decide the match")
	expect_eq(tdm.match_winner, Team.Id.RED, "Red wins the match")
	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.MATCH_END, "the match ends after the round end delay")
	expect_eq(director.phase, MatchDirector.Phase.COMPLETE, "the director's match is complete")
	expect_eq(results, [[Team.Id.RED, "rounds"]], "match_finished names Red")
	tdm.tick(Time.get_ticks_msec() + 1000000)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.MATCH_END, "the match end waits for the admin")

	# The round limit ends a match that nobody won outright.
	director.prepare_match(MatchSettings.from_dict({"mode": 1, "rounds_to_win": 1, "round_limit": 1, "swap_sides_at_half": true}))
	director.start_match([10, 11])
	tdm = director.mode as TeamDeathmatchMode
	expect_eq(tdm.round_number, 1, "a restart begins at round 1")
	expect_eq(tdm.team_scores[Team.Id.RED], 0, "a restart clears the scores")
	tdm.tick(tdm.phase_ends_msec)
	tdm.tick(tdm.phase_ends_msec)
	expect(tdm.match_decided, "the round limit decides the match")
	expect(not tdm.half_time, "a one-round match has no half time")
	expect_eq(tdm.match_winner, Team.Id.NONE, "a 0 : 0 match is a draw")
	fixture.dispose()


func test_joining_leaving_and_team_moves() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var tdm := start_tdm(fixture, [10, 11, 12, 13])
	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.LIVE, "round 1 is live")

	# A late joiner gets a team but waits for the next round.
	director.on_player_joined(14)
	expect_eq(director.get_team_for_player(14), Team.Id.RED, "the late joiner fills the smaller team")
	expect(fixture.players.get_player(14) == null, "and has no body until the next round")

	# A move during the round waits for the next one.
	expect(director.set_player_team(12, Team.Id.BLUE), "the admin moves a Red player to Blue")
	expect_eq(director.get_team_for_player(12), Team.Id.RED, "the move waits for the next round")
	expect_eq(int(director.get_next_teams()[12]), Team.Id.BLUE, "but shows as pending")
	expect(not director.set_player_team(999, Team.Id.BLUE), "unknown players cannot be moved")
	expect(not director.set_player_team(12, 7), "unknown teams are refused")

	# Disconnecting the whole Blue team ends the round.
	director.remove_player(11)
	director.remove_player(13)
	await process_frame
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.ROUND_END, "Blue left: the round ends")
	expect_eq(tdm.round_winner, Team.Id.RED, "Red wins it")
	expect_eq(director.get_team_for_player(11), Team.Id.NONE, "players who left have no team")

	# Next round: the pending move applies and the teams are balanced again (auto-balance).
	await create_timer(0.35).timeout
	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.FREEZE, "round 2 starts")
	expect_eq(director.get_team_for_player(12), Team.Id.BLUE, "the moved player is Blue now")
	expect_eq(tdm.get_team_member_count(Team.Id.RED), 2, "two Red")
	expect_eq(tdm.get_team_member_count(Team.Id.BLUE), 1, "one Blue")
	expect(fixture.players.get_player(14) != null, "the late joiner plays from round 2")
	var moved: CharacterBody3D = fixture.players.get_player(12)
	expect_eq(moved.team_id, Team.Id.BLUE, "the moved player's body is on Blue")
	expect_eq(moved.player_color, Team.BLUE_COLOR, "and painted blue")
	expect(is_in_zone(fixture, 12, "BlueSpawn"), "and starts in the Blue zone")

	# Balancing moves the latest players off a team two bigger than the other.
	tdm.roster = {10: Team.Id.RED, 12: Team.Id.RED, 14: Team.Id.RED, 15: Team.Id.RED, 16: Team.Id.BLUE}
	var balanced := tdm.rebalance_teams()
	expect(balanced.size() == 1 and balanced[0] == 15, "one player is moved: the last to join Red")
	expect_eq(tdm.get_team_member_count(Team.Id.RED), 3, "3 Red")
	expect_eq(tdm.get_team_member_count(Team.Id.BLUE), 2, "2 Blue")

	# Spectators and shuffles.
	tdm.roster = {10: Team.Id.RED, 12: Team.Id.BLUE, 14: Team.Id.RED}
	tdm.pending_teams.clear()
	expect(director.set_player_team(14, Team.Id.NONE), "a player can be made a spectator")
	expect_eq(int(director.get_next_teams()[14]), Team.Id.NONE, "spectating from the next round")
	expect(director.shuffle_teams(), "teams can be shuffled")
	var next_teams := director.get_next_teams()
	var red := 0
	var blue := 0
	for peer_id in next_teams:
		red += 1 if next_teams[peer_id] == Team.Id.RED else 0
		blue += 1 if next_teams[peer_id] == Team.Id.BLUE else 0
	expect_eq([red, blue], [1, 1], "a shuffle splits the two players evenly")
	expect_eq(int(next_teams[14]), Team.Id.NONE, "and leaves the spectator out")
	fixture.dispose()

	# In warmup a move applies at once, and fills the empty team to start the round.
	var warmup_fixture := create_fixture()
	warmup_fixture.match_director.settings.auto_balance = false
	var warmup := start_tdm(warmup_fixture, [10])
	warmup.roster[11] = Team.Id.RED
	expect_eq(warmup.round_phase, TeamDeathmatchMode.RoundPhase.WARMUP, "two Red players and no Blue: still warmup")
	expect(warmup_fixture.match_director.set_player_team(11, Team.Id.BLUE), "moving a warmup player to the empty team")
	expect_eq(warmup.round_phase, TeamDeathmatchMode.RoundPhase.FREEZE, "starts the round")
	expect_eq(warmup_fixture.players.get_player(11).player_color, Team.BLUE_COLOR, "with the moved player in blue")
	warmup_fixture.dispose()
