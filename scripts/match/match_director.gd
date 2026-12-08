class_name MatchDirector
extends Node
## Server-side owner of match phases and player outcomes.

signal phase_changed(new_phase: Phase)
signal match_finished(winning_team_id: int, reason: String)

enum Phase { LOBBY, IN_PROGRESS, COMPLETE }

@export var rules: MatchRules

var phase: Phase = Phase.LOBBY
var player_teams: Dictionary[int, int] = {}
var finished_teams: Dictionary[int, bool] = {}


func _ready() -> void:
	if rules == null:
		rules = MatchRules.new()


func start_match() -> bool:
	if not multiplayer.is_server() or phase != Phase.LOBBY:
		return false
	phase = Phase.IN_PROGRESS
	phase_changed.emit(phase)
	return true


func reset_for_playtest() -> void:
	if not multiplayer.is_server():
		return
	phase = Phase.IN_PROGRESS
	player_teams.clear()
	finished_teams.clear()
	phase_changed.emit(phase)


func register_player(peer_id: int, team_id: int = -1) -> void:
	if not multiplayer.is_server() or phase == Phase.COMPLETE:
		return
	if team_id < 0:
		var team_size := maxi(rules.team_size, 1)
		team_id = floori(float(player_teams.size()) / float(team_size))
	player_teams[peer_id] = team_id


func remove_player(peer_id: int) -> void:
	if not multiplayer.is_server() or not player_teams.has(peer_id):
		return
	var team_id: int = player_teams[peer_id]
	player_teams.erase(peer_id)
	check_for_winner(team_id)


func eliminate_player(peer_id: int) -> void:
	if not multiplayer.is_server() or not player_teams.has(peer_id):
		return
	var team_id: int = player_teams[peer_id]
	player_teams.erase(peer_id)
	check_for_winner(team_id)


func mark_player_extracted(peer_id: int) -> void:
	if not multiplayer.is_server() or not player_teams.has(peer_id):
		return
	var team_id: int = player_teams[peer_id]
	finished_teams[team_id] = true
	player_teams.erase(peer_id)
	check_for_winner(team_id)


func get_team_for_player(peer_id: int) -> int:
	return player_teams.get(peer_id, -1)


func check_for_winner(removed_team_id: int) -> void:
	if phase != Phase.IN_PROGRESS:
		return
	var remaining_teams: Dictionary[int, bool] = {}
	for team_id in player_teams.values():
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
	phase = Phase.COMPLETE
	phase_changed.emit(phase)
	match_finished.emit(winner, "last_team_or_extraction")
