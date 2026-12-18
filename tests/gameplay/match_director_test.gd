extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	use_server_peer()
	var director_script: GDScript = load("res://scripts/match/match_director.gd")
	var settings_script: GDScript = load("res://scripts/match/match_settings.gd")

	# Default rules & LOBBY -> IN_PROGRESS -> COMPLETE via elimination
	var director: Node = director_script.new()
	root.add_child(director)
	expect(director.settings != null, "MatchDirector creates default MatchSettings on _ready")
	expect(director.mode is SandboxMode, "MatchDirector starts in the sandbox mode")

	var phases: Array[int] = []
	var results: Array[Array] = []
	director.phase_changed.connect(func(new_phase: int) -> void: phases.append(new_phase))
	director.match_finished.connect(func(winner: int, reason: String) -> void: results.append([winner, reason]))

	expect(director.start_match(), "start_match transitions LOBBY -> IN_PROGRESS")
	expect(not director.start_match(), "start_match rejects duplicate call when IN_PROGRESS")
	expect_eq(director.phase, director_script.Phase.IN_PROGRESS, "phase is IN_PROGRESS")

	director.settings.team_size = 2
	director.register_player(10)
	director.register_player(11)
	director.register_player(12)
	expect_eq(director.get_team_for_player(10), 0, "first player assigned team 0")
	expect_eq(director.get_team_for_player(11), 0, "second player assigned team 0")
	expect_eq(director.get_team_for_player(12), 1, "third player assigned team 1")
	expect_eq(director.get_team_for_player(999), -1, "unknown peer returns -1")

	director.eliminate_player(10)
	expect_eq(director.phase, director_script.Phase.IN_PROGRESS, "match continues while 2 teams remain")
	director.remove_player(11)
	expect_eq(director.phase, director_script.Phase.COMPLETE, "match completes when 1 team remains")
	expect_eq(results.size(), 1, "match_finished emitted once")
	expect_eq(results[0][0], 1, "remaining team 1 wins")
	expect_eq(results[0][1], "last_team_or_extraction", "reason matches expected constant")

	# Registrations ignored when COMPLETE
	director.register_player(13, 2)
	expect_eq(director.get_team_for_player(13), -1, "cannot register player in COMPLETE match")
	director.free()

	# Extraction win condition when sole remaining team extracts
	var ext_director: Node = director_script.new()
	ext_director.settings = settings_script.new()
	root.add_child(ext_director)
	var ext_results: Array[int] = []
	ext_director.match_finished.connect(func(winner: int, _r: String) -> void: ext_results.append(winner))
	ext_director.start_match()
	ext_director.register_player(1, 5)
	ext_director.register_player(2, 6)
	ext_director.eliminate_player(2) # Now match completes with team 5 remaining
	expect_eq(ext_results.size(), 1, "elimination victory triggers match_finished")
	ext_director.free()

	# Guard: removing unknown peer or checking winner in LOBBY is safe no-op
	var lobby_dir: Node = director_script.new()
	root.add_child(lobby_dir)
	lobby_dir.register_player(1, 0)
	lobby_dir.remove_player(1)
	lobby_dir.remove_player(999)
	lobby_dir.eliminate_player(999)
	lobby_dir.mark_player_extracted(999)
	expect_eq(lobby_dir.phase, director_script.Phase.LOBBY, "lobby director stays in LOBBY")
	lobby_dir.free()

	# Team 0 extracts, then remaining team 1 gets eliminated -> finished_teams.size()==1 wins (team 0)
	var ext_win_dir: Node = director_script.new()
	root.add_child(ext_win_dir)
	var ext_win_results: Array[int] = []
	ext_win_dir.match_finished.connect(func(winner: int, _r: String) -> void: ext_win_results.append(winner))
	ext_win_dir.start_match()
	ext_win_dir.register_player(1, 0)
	ext_win_dir.register_player(2, 1)
	ext_win_dir.mark_player_extracted(1)
	expect_eq(ext_win_dir.phase, director_script.Phase.COMPLETE, "1 remaining team wins when other extracts")
	expect_eq(ext_win_results[0], 1, "remaining team 1 wins")
	ext_win_dir.free()

	# When 2 teams are active, 1 extracts, and the last non-extracted team is eliminated -> finished_teams wins
	var ext_fallback_dir: Node = director_script.new()
	root.add_child(ext_fallback_dir)
	var fb_winners: Array[int] = []
	ext_fallback_dir.match_finished.connect(func(winner: int, _r: String) -> void: fb_winners.append(winner))
	ext_fallback_dir.start_match()
	ext_fallback_dir.register_player(1, 0)
	ext_fallback_dir.register_player(2, 1)
	ext_fallback_dir.register_player(3, 2)
	ext_fallback_dir.mark_player_extracted(1)
	expect_eq(ext_fallback_dir.phase, director_script.Phase.IN_PROGRESS, "2 remaining teams keep match in progress")
	ext_fallback_dir.eliminate_player(2)
	expect_eq(ext_fallback_dir.phase, director_script.Phase.COMPLETE, "completes when 1 team remains")
	expect_eq(fb_winners[0], 2, "surviving team 2 wins")
	ext_fallback_dir.free()

	# Solo extraction when only 1 team registered
	var solo_director: Node = director_script.new()
	root.add_child(solo_director)
	var solo_winners: Array[int] = []
	solo_director.match_finished.connect(func(winner: int, _r: String) -> void: solo_winners.append(winner))
	solo_director.start_match()
	solo_director.register_player(1, 7)
	solo_director.mark_player_extracted(1)
	expect_eq(solo_director.phase, director_script.Phase.COMPLETE, "extracting sole player completes match")
	expect_eq(solo_winners[0], 7, "extracting team 7 wins when no teams remain")

	# Non-server guards
	use_client_peer()
	expect(not solo_director.start_match(), "non-server cannot start_match")
	use_server_peer()

	expect_eq(phases.size(), 2, "phase_changed emitted for IN_PROGRESS and COMPLETE")
	solo_director.free()
	return true
