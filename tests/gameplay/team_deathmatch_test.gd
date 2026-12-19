extends "res://tests/test_case.gd"
## Game mode switching, Team Deathmatch teams and colours, friendly fire and kill credit.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(_peer_id: int) -> String:
	return "Tester"
"""


func run_tests() -> Variant:
	test_mode_switching()
	await test_team_assignment_and_colours()
	test_friendly_fire()
	test_kill_credit()
	return true


func create_fixture() -> RefCounted:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	return fixture


func test_mode_switching() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	expect(director.mode is SandboxMode, "the server starts in the sandbox mode")
	expect(director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH), "the mode can change before the match starts")
	expect(director.mode is TeamDeathmatchMode, "Team Deathmatch is active")
	expect_eq(director.settings.mode, MatchSettings.Mode.TEAM_DEATHMATCH, "settings record the active mode")
	expect_eq(director.get_children().size(), 1, "the old mode node is gone")
	var tdm := director.mode
	expect(director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH), "choosing the same mode again is accepted")
	expect(director.mode == tdm, "choosing the same mode again keeps the mode and its teams")

	expect(not director.allows_bots(), "Team Deathmatch has no bots")
	expect_eq(fixture.bots.spawn_bot(Vector3(5.0, 0.0, 5.0)), -1, "bots do not spawn in Team Deathmatch")
	expect(not director.has_extraction_and_zone(), "Team Deathmatch has no zone or extraction")

	director.start_match()
	expect(not director.set_mode(MatchSettings.Mode.SANDBOX), "the mode cannot change once the match started")
	expect(director.mode is TeamDeathmatchMode, "the mode stays after a refused change")
	fixture.dispose()

	var sandbox_fixture := create_fixture()
	expect(sandbox_fixture.match_director.allows_bots(), "the sandbox keeps bots")
	expect(sandbox_fixture.match_director.has_extraction_and_zone(), "the sandbox keeps the zone and extraction")
	expect(sandbox_fixture.bots.spawn_bot(Vector3(5.0, 0.0, 5.0)) >= 0, "bots spawn in the sandbox")
	sandbox_fixture.dispose()

	var args := PackedStringArray(["--join=1.2.3.4", "--mode=tdm"])
	expect_eq(MatchSettings.mode_from_args(args, MatchSettings.Mode.SANDBOX), MatchSettings.Mode.TEAM_DEATHMATCH, "--mode=tdm picks Team Deathmatch")
	args = PackedStringArray(["--mode=Team_Deathmatch"])
	expect_eq(MatchSettings.mode_from_args(args, MatchSettings.Mode.SANDBOX), MatchSettings.Mode.TEAM_DEATHMATCH, "the long mode name works, in any case")
	args = PackedStringArray(["--mode=sandbox"])
	expect_eq(MatchSettings.mode_from_args(args, MatchSettings.Mode.TEAM_DEATHMATCH), MatchSettings.Mode.SANDBOX, "--mode=sandbox picks the sandbox")
	expect_eq(MatchSettings.mode_from_args(PackedStringArray(), MatchSettings.Mode.TEAM_DEATHMATCH), MatchSettings.Mode.TEAM_DEATHMATCH, "no --mode keeps the fallback")

	var settings := MatchSettings.from_dict({
		"mode": 1,
		"rounds_to_win": 10,
		"round_limit": 3,
		"round_seconds": 5.0,
		"freeze_seconds": "lots",
		"friendly_fire": true,
		"team_kill_penalty": 0,
	})
	expect_eq(settings.mode, MatchSettings.Mode.TEAM_DEATHMATCH, "from_dict reads the mode")
	expect_eq(settings.round_limit, 19, "the round limit leaves room to reach rounds to win")
	expect_eq(settings.round_seconds, 30, "round time is clamped to at least 30 s")
	expect_eq(settings.freeze_seconds, 10, "a value of the wrong type keeps the default")
	expect(settings.friendly_fire, "from_dict reads booleans")
	expect(settings.team_kill_penalty, "a non-boolean keeps the default")
	expect_eq(MatchSettings.from_dict({"mode": 99}).mode, MatchSettings.Mode.TIMED_DEATHMATCH, "an unknown mode is clamped to the last one")
	expect_eq(MatchSettings.from_dict(settings.to_dict()).to_dict(), settings.to_dict(), "to_dict and from_dict round-trip")


func test_team_assignment_and_colours() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var registry: PlayerRegistry = fixture.players
	director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH)
	director.start_match()

	for peer_id in [10, 11, 12, 13, 14]:
		expect(registry.spawn_player(peer_id), "spawns peer %d" % peer_id)
		var player := registry.get_player(peer_id)
		director.register_player(peer_id, int(player.get("team_id")))
	var expected_teams: Array[int] = [Team.Id.RED, Team.Id.BLUE, Team.Id.RED, Team.Id.BLUE, Team.Id.RED]
	var peer_ids: Array[int] = [10, 11, 12, 13, 14]
	for index in range(peer_ids.size()):
		var player := registry.get_player(peer_ids[index])
		expect_eq(int(player.get("team_id")), expected_teams[index], "peer %d joins the smaller team" % peer_ids[index])
		expect_eq(player.get("player_color"), Team.get_color(expected_teams[index]), "peer %d wears their team colour" % peer_ids[index])
		expect_eq(director.get_team_for_player(peer_ids[index]), expected_teams[index], "the director knows peer %d's team" % peer_ids[index])

	# Death and respawn keep the team; a dead player still has one.
	director.eliminate_player(11)
	registry.eliminate_player(11)
	expect_eq(director.get_team_for_player(11), Team.Id.BLUE, "a dead player keeps their team")
	expect(not director.player_teams.has(11), "a dead player is out of play")
	await create_timer(0.4).timeout
	registry.respawn_peers([11])
	expect_eq(int(registry.get_player(11).get("team_id")), Team.Id.BLUE, "a respawned player is on the same team")
	expect_eq(registry.get_player(11).get("player_color"), Team.BLUE_COLOR, "and wears the same colour")

	director.reset_for_playtest()
	expect_eq(director.get_team_for_player(12), Team.Id.RED, "a playtest reset keeps the teams")

	# Leaving frees the slot, so the next joiner fills the smaller team.
	director.remove_player(10)
	director.remove_player(12)
	expect_eq(director.get_team_for_player(10), Team.Id.NONE, "a player who left has no team")
	expect(registry.spawn_player(15), "spawns peer 15")
	expect_eq(int(registry.get_player(15).get("team_id")), Team.Id.RED, "the next joiner fills the smaller team")
	fixture.dispose()

	# The sandbox keeps filling teams of four in join order, with per-player colours.
	var sandbox_fixture := create_fixture()
	var sandbox_registry: PlayerRegistry = sandbox_fixture.players
	for peer_id in range(1, 6):
		sandbox_registry.spawn_player(peer_id)
	expect_eq(int(sandbox_registry.get_player(4).get("team_id")), 0, "sandbox: the fourth player is on team 0")
	expect_eq(int(sandbox_registry.get_player(5).get("team_id")), 1, "sandbox: the fifth player starts team 1")
	expect_eq(sandbox_registry.get_player(3).get("player_color"), PlayerRegistry.PLAYER_COLORS[3], "sandbox: colours stay per player")
	sandbox_fixture.dispose()


func test_friendly_fire() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var combat: CombatService = fixture.combat_service
	director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH)
	director.start_match()
	# Joining order makes 10 and 12 Red, 11 Blue.
	for peer_id in [10, 11, 12]:
		fixture.players.spawn_player(peer_id)
		director.register_player(peer_id, int(fixture.players.get_player(peer_id).get("team_id")))
	var teammate: CharacterBody3D = fixture.players.get_player(12)
	var enemy: CharacterBody3D = fixture.players.get_player(11)
	var teammate_torso: Area3D = teammate.find_child("TorsoHitbox", true, false)
	var enemy_torso: Area3D = enemy.find_child("TorsoHitbox", true, false)
	var teammate_health: HealthComponent = teammate.get_node("Health")
	var enemy_health: HealthComponent = enemy.get_node("Health")
	var teammate_torso_before := float(teammate_health.body_part_health["torso"])
	expect(director.settings.friendly_fire, "friendly fire is on by default")
	expect(director.can_damage(10, 12), "with the default settings teammates can hurt each other")
	director.settings.friendly_fire = false
	var enemy_torso_before := float(enemy_health.body_part_health["torso"])

	expect(not director.can_damage(10, 12), "teammates cannot hurt each other with friendly fire off")
	expect(director.can_damage(10, 11), "enemies can hurt each other")
	expect(director.can_damage(12, 12), "players can hurt themselves (their own grenade)")
	expect(director.can_damage(0, 12), "damage with no player behind it still applies")

	expect(not combat.apply_hitbox_damage(teammate_torso, 10.0, 10), "a teammate's bullet does no damage")
	expect_near(float(teammate_health.body_part_health["torso"]), teammate_torso_before, 0.01, "the teammate's torso is untouched")
	expect(not combat.destroy_hitbox_body_part(teammate_torso, 10), "a teammate's grenade blast does no damage")
	expect_near(float(teammate_health.body_part_health["torso"]), teammate_torso_before, 0.01, "the teammate's torso survives the blast")
	expect(not combat.kill_actor(teammate, 10), "kill_actor respects friendly fire too")
	expect(combat.apply_hitbox_damage(enemy_torso, 10.0, 10), "an enemy's bullet does damage")
	expect(float(enemy_health.body_part_health["torso"]) < enemy_torso_before, "the enemy's torso took damage")
	expect(combat.apply_hitbox_damage(teammate_torso, 10.0, 12), "self-damage still applies")

	director.settings.friendly_fire = true
	expect(director.can_damage(10, 12), "friendly fire on lets teammates hurt each other")
	expect(combat.apply_hitbox_damage(teammate_torso, 10.0, 10), "with friendly fire on a teammate's bullet does damage")
	fixture.dispose()

	var sandbox_fixture := create_fixture()
	sandbox_fixture.match_director.register_player(1, 0)
	sandbox_fixture.match_director.register_player(2, 0)
	expect(sandbox_fixture.match_director.can_damage(1, 2), "the sandbox has no friendly fire protection")
	sandbox_fixture.dispose()


func test_kill_credit() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH)
	director.start_match()
	for peer_id in [10, 11, 12]:
		director.register_player(peer_id)
	expect_eq(director.get_team_for_player(10), Team.Id.RED, "register_player with no team picks one: Red first")
	expect_eq(director.get_team_for_player(11), Team.Id.BLUE, "then Blue")
	expect_eq(director.get_kill_credit(10, 11), 1, "killing an enemy is worth one kill")
	expect_eq(director.get_kill_credit(10, 12), -1, "a team kill costs a kill")
	director.settings.team_kill_penalty = false
	expect_eq(director.get_kill_credit(10, 12), 0, "without the penalty a team kill is worth nothing")
	fixture.dispose()

	var sandbox_fixture := create_fixture()
	sandbox_fixture.match_director.register_player(1, 0)
	sandbox_fixture.match_director.register_player(2, 0)
	expect_eq(sandbox_fixture.match_director.get_kill_credit(1, 2), 1, "the sandbox counts every kill")
	sandbox_fixture.dispose()
