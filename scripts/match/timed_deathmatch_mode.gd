class_name TimedDeathmatchMode
extends TeamDeathmatchMode
## Red against Blue on a clock. One match of match_minutes after a start countdown
## (freeze_seconds); a player who dies comes straight back in their team's spawn zone. Every kill
## adds to the killer's team score (a team kill takes one away if team_kill_penalty is on), and
## the team with more kills when time runs out wins.
## Teams, spawn zones and damage rules come from TeamDeathmatchMode; the round phases are reused:
## WARMUP (waiting for both teams), FREEZE (start countdown), LIVE, MATCH_END. No ROUND_END.

## Seconds between a death and the respawn. Just long enough for the dead body to despawn
## (PlayerRegistry.ELIMINATED_BODY_LIFETIME), so the new one can take its node name.
const RESPAWN_DELAY_MSEC := 300

## peer_id -> when they respawn, in Time.get_ticks_msec().
var pending_respawns: Dictionary[int, int] = {}


func get_mode_id() -> MatchSettings.Mode:
	return MatchSettings.Mode.TIMED_DEATHMATCH


func uses_economy() -> bool:
	return false


# --- Teams --------------------------------------------------------------------------------------

## Team moves apply at once: there are no rounds to wait for.
func is_round_running() -> bool:
	return false


func after_team_changes() -> void:
	if round_phase == RoundPhase.FREEZE or round_phase == RoundPhase.LIVE:
		for peer_id in roster:
			if get_body_team(peer_id) != roster[peer_id]:
				respawn_or_remove(peer_id)
		broadcast()
		return
	super.after_team_changes()


func respawn_or_remove(peer_id: int) -> void:
	pending_respawns.erase(peer_id)
	var team_id := get_team_for_player(peer_id)
	if Team.is_playable(team_id):
		spawn_player_in_zone(peer_id, team_id, get_spawn_positions(team_id, 1)[0], round_phase == RoundPhase.FREEZE)
	else:
		remove_body(peer_id)


# --- Match --------------------------------------------------------------------------------------

func on_match_started(peer_ids: Array[int]) -> void:
	pending_respawns.clear()
	super.on_match_started(peer_ids)


## Starts the one and only "round": everybody spawns in their zone for the countdown.
func start_round() -> void:
	sides_swapped = false
	half_time = false
	round_number = 1
	round_winner = Team.Id.NONE
	pending_respawns.clear()
	clear_round_leftovers()
	director.player_teams.clear()
	for peer_id in roster:
		if not Team.is_playable(roster[peer_id]):
			remove_body(peer_id)
	for team_id in TEAMS:
		var members := get_team_members(team_id)
		var positions := get_spawn_positions(team_id, members.size())
		for index in range(members.size()):
			spawn_player_in_zone(members[index], team_id, positions[index], true)
	round_phase = RoundPhase.FREEZE
	if get_settings().freeze_seconds <= 0:
		begin_live()
		return
	phase_ends_msec = Time.get_ticks_msec() + get_settings().freeze_seconds * 1000
	broadcast()


func begin_live() -> void:
	round_phase = RoundPhase.LIVE
	phase_ends_msec = Time.get_ticks_msec() + get_settings().match_minutes * 60 * 1000
	set_everyone_locked(false)
	broadcast()


## Time is up: the team with more kills wins, equal kills is a draw.
func end_timed_match() -> void:
	pending_respawns.clear()
	match_decided = true
	var red_score := team_scores[Team.Id.RED]
	var blue_score := team_scores[Team.Id.BLUE]
	match_winner = Team.Id.NONE
	if red_score > blue_score:
		match_winner = Team.Id.RED
	elif blue_score > red_score:
		match_winner = Team.Id.BLUE
	set_everyone_locked(true)
	end_match()


func set_everyone_locked(locked: bool) -> void:
	var registry := get_registry()
	if registry == null:
		return
	for player in registry.get_players():
		(player.get_node("State") as PlayerState).actions_locked = locked


func tick(now_msec: int) -> void:
	if round_phase == RoundPhase.FREEZE or round_phase == RoundPhase.LIVE:
		process_respawns(now_msec)
	if phase_ends_msec <= 0 or now_msec < phase_ends_msec:
		return
	match round_phase:
		RoundPhase.FREEZE:
			begin_live()
		RoundPhase.LIVE:
			end_timed_match()


func process_respawns(now_msec: int) -> void:
	var respawned := false
	for peer_id in pending_respawns.keys():
		if now_msec < pending_respawns[peer_id]:
			continue
		if roster.has(peer_id):
			respawn_or_remove(peer_id)
			respawned = true
		pending_respawns.erase(peer_id)
	if respawned:
		broadcast()


## Nobody is ever "out", so a team with nobody alive doesn't end anything.
func queue_round_end_check() -> void:
	pass


# --- Player events ------------------------------------------------------------------------------

func on_player_joined(peer_id: int) -> bool:
	if round_phase != RoundPhase.LIVE:
		return super.on_player_joined(peer_id)
	var team_id := assign_team(peer_id, 0)
	spawn_player_in_zone(peer_id, team_id, get_spawn_positions(team_id, 1)[0], false)
	broadcast()
	return false


func on_player_eliminated(peer_id: int, _team_id: int) -> void:
	if round_phase == RoundPhase.FREEZE or round_phase == RoundPhase.LIVE:
		pending_respawns[peer_id] = Time.get_ticks_msec() + RESPAWN_DELAY_MSEC


func on_player_left(peer_id: int, team_id: int, was_in_play: bool) -> void:
	pending_respawns.erase(peer_id)
	super.on_player_left(peer_id, team_id, was_in_play)


func on_kill(killer_peer_id: int, _victim_peer_id: int, credit: int, _source: String = "") -> void:
	if round_phase != RoundPhase.LIVE:
		return
	var team_id := get_team_for_player(killer_peer_id)
	if not Team.is_playable(team_id) or credit == 0:
		return
	team_scores[team_id] += credit
	broadcast()


# --- State for clients --------------------------------------------------------------------------

func get_match_state() -> Dictionary:
	var state := super.get_match_state()
	state["match_minutes"] = get_settings().match_minutes
	state["instant_respawn"] = true
	return state
