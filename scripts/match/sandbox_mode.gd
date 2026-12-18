class_name SandboxMode
extends GameMode
## The original playtest: free-for-all teams filled in join order, bots, the shrinking zone and
## the test extraction point. The last team standing wins, or the team that extracted.

var finished_teams: Dictionary[int, bool] = {}


func get_mode_id() -> MatchSettings.Mode:
	return MatchSettings.Mode.SANDBOX


func on_match_reset() -> void:
	finished_teams.clear()


func assign_team(_peer_id: int, slot: int) -> int:
	return floori(float(slot) / float(maxi(get_settings().team_size, 1)))


func on_player_eliminated(_peer_id: int, team_id: int) -> void:
	check_for_winner(team_id)


func on_player_extracted(_peer_id: int, team_id: int) -> void:
	finished_teams[team_id] = true
	check_for_winner(team_id)


func on_player_left(_peer_id: int, team_id: int, was_in_play: bool) -> void:
	if was_in_play:
		check_for_winner(team_id)


func has_extraction_and_zone() -> bool:
	return true


func check_for_winner(removed_team_id: int) -> void:
	if director.phase != MatchDirector.Phase.IN_PROGRESS:
		return
	var remaining_teams: Dictionary[int, bool] = {}
	for team_id in director.player_teams.values():
		remaining_teams[team_id] = true
	if remaining_teams.size() > 1:
		return
	var winner := -1
	if not remaining_teams.is_empty():
		winner = int(remaining_teams.keys()[0])
	elif finished_teams.has(removed_team_id):
		winner = removed_team_id
	elif finished_teams.size() == 1:
		winner = int(finished_teams.keys()[0])
	director.finish_match(winner, "last_team_or_extraction")
