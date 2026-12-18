class_name TeamDeathmatchMode
extends GameMode
## Red against Blue in rounds, like CS without the bomb. Each round starts with a freeze time in
## the teams' spawn zones; a team wins the round by wiping out the other, or by having more
## players alive when the timer runs out. The first team to rounds_to_win wins the match.
## At half time the teams swap spawn zones. See docs/plans/team_deathmatch.md.

enum RoundPhase { WARMUP, FREEZE, LIVE, ROUND_END, MATCH_END }

const HALF_TIME_EXTRA_SECONDS := 5
const TEAMS: Array[int] = [Team.Id.RED, Team.Id.BLUE]

## peer_id -> Team.Id (NONE = spectating) for every player in the match, alive or dead.
var roster: Dictionary[int, int] = {}
## Team moves made during a round. They apply when the next round starts.
var pending_teams: Dictionary[int, int] = {}
var round_phase: RoundPhase = RoundPhase.WARMUP
## The round being played, from 1. 0 before the first round.
var round_number := 0
var team_scores: Dictionary[int, int] = {Team.Id.RED: 0, Team.Id.BLUE: 0}
## True while the teams play from each other's spawn zones (second half).
var sides_swapped := false
## The round that just ended was the last one of the first half; sides swap at the next round.
var half_time := false
var match_decided := false
var round_winner: int = Team.Id.NONE
var match_winner: int = Team.Id.NONE
## When the current phase ends, in Time.get_ticks_msec(). 0 when it has no end (warmup, match end).
var phase_ends_msec := 0
var round_end_check_queued := false


func get_mode_id() -> MatchSettings.Mode:
	return MatchSettings.Mode.TEAM_DEATHMATCH


func has_fixed_teams() -> bool:
	return true


func allows_playtest_controls() -> bool:
	return false


func allows_bots() -> bool:
	return false


# --- Teams --------------------------------------------------------------------------------------

func assign_team(peer_id: int, _slot: int) -> int:
	if not roster.has(peer_id):
		roster[peer_id] = get_smaller_team()
	return roster[peer_id]


func get_team_for_player(peer_id: int) -> int:
	return int(roster.get(peer_id, Team.Id.NONE))


func get_player_color(_peer_id: int, team_id: int) -> Color:
	return Team.get_color(team_id)


func on_player_registered(peer_id: int, team_id: int) -> void:
	if Team.is_playable(team_id):
		roster[peer_id] = team_id


func get_next_teams() -> Dictionary:
	var next_teams: Dictionary = roster.duplicate()
	next_teams.merge(pending_teams, true)
	return next_teams


func are_teammates(first_peer_id: int, second_peer_id: int) -> bool:
	var first_team := get_team_for_player(first_peer_id)
	return Team.is_playable(first_team) and first_team == get_team_for_player(second_peer_id)


func get_team_members(team_id: int) -> Array[int]:
	var members: Array[int] = []
	for peer_id in roster:
		if roster[peer_id] == team_id:
			members.append(peer_id)
	return members


func get_team_member_count(team_id: int) -> int:
	return get_team_members(team_id).size()


## Red on a tie, so the first player to join is Red.
func get_smaller_team() -> int:
	if get_team_member_count(Team.Id.BLUE) < get_team_member_count(Team.Id.RED):
		return Team.Id.BLUE
	return Team.Id.RED


func is_round_running() -> bool:
	return round_phase == RoundPhase.FREEZE or round_phase == RoundPhase.LIVE or round_phase == RoundPhase.ROUND_END


## During a round the move waits for the next round; otherwise it applies now.
func set_player_team(peer_id: int, team_id: int) -> bool:
	if not place_player(peer_id, team_id):
		return false
	after_team_changes()
	return true


## Splits the players (not the spectators) into two random, even teams.
func shuffle_teams() -> bool:
	var next_teams := get_next_teams()
	var players: Array[int] = []
	for peer_id in next_teams:
		if Team.is_playable(int(next_teams[peer_id])):
			players.append(peer_id)
	players.shuffle()
	for index in range(players.size()):
		place_player(players[index], TEAMS[index % 2])
	after_team_changes()
	return true


func place_player(peer_id: int, team_id: int) -> bool:
	if not roster.has(peer_id) or not (Team.is_playable(team_id) or team_id == Team.Id.NONE):
		return false
	if is_round_running():
		if roster[peer_id] == team_id:
			pending_teams.erase(peer_id)
		else:
			pending_teams[peer_id] = team_id
	else:
		roster[peer_id] = team_id
	return true


func after_team_changes() -> void:
	if round_phase == RoundPhase.WARMUP:
		for peer_id in roster:
			var body_team := get_body_team(peer_id)
			if body_team != roster[peer_id]:
				spawn_or_remove_for_warmup(peer_id)
		if start_round_if_ready():
			return
	broadcast()


## The team of the peer's current body, or NONE when they have no body.
func get_body_team(peer_id: int) -> int:
	var registry := get_registry()
	var player: CharacterBody3D = registry.get_player(peer_id) if registry != null else null
	return int(player.get("team_id")) if player != null else Team.Id.NONE


func apply_pending_teams() -> void:
	for peer_id in pending_teams:
		if roster.has(peer_id):
			roster[peer_id] = pending_teams[peer_id]
	pending_teams.clear()


## Moves the latest players from the bigger team until the teams differ by at most one.
func rebalance_teams() -> Array[int]:
	var moved: Array[int] = []
	while true:
		var red := get_team_members(Team.Id.RED)
		var blue := get_team_members(Team.Id.BLUE)
		if absi(red.size() - blue.size()) < 2:
			break
		var from_team := red if red.size() > blue.size() else blue
		var peer_id: int = from_team.back()
		roster[peer_id] = Team.get_opponent(roster[peer_id])
		moved.append(peer_id)
	return moved


# --- Match and rounds ---------------------------------------------------------------------------

func on_match_started(peer_ids: Array[int]) -> void:
	round_number = 0
	team_scores = {Team.Id.RED: 0, Team.Id.BLUE: 0}
	sides_swapped = false
	half_time = false
	match_decided = false
	round_winner = Team.Id.NONE
	match_winner = Team.Id.NONE
	apply_pending_teams()
	for peer_id in roster.keys():
		if not peer_ids.has(peer_id):
			roster.erase(peer_id)
	for peer_id in peer_ids:
		assign_team(peer_id, 0)
	if not start_round_if_ready():
		enter_warmup()


## Waiting for both teams to have a player. Everyone on a team can walk around.
func enter_warmup() -> void:
	round_phase = RoundPhase.WARMUP
	phase_ends_msec = 0
	director.player_teams.clear()
	for peer_id in roster:
		spawn_or_remove_for_warmup(peer_id)
	broadcast()


func spawn_or_remove_for_warmup(peer_id: int) -> void:
	var team_id := get_team_for_player(peer_id)
	if Team.is_playable(team_id):
		spawn_player_in_zone(peer_id, team_id, get_spawn_positions(team_id, 1)[0], false)
	else:
		remove_body(peer_id)


func both_teams_have_players() -> bool:
	return get_team_member_count(Team.Id.RED) > 0 and get_team_member_count(Team.Id.BLUE) > 0


func start_round_if_ready() -> bool:
	apply_pending_teams()
	if get_settings().auto_balance:
		rebalance_teams()
	if not both_teams_have_players():
		return false
	start_round()
	return true


func start_round() -> void:
	if half_time:
		sides_swapped = not sides_swapped
		half_time = false
	round_number += 1
	round_winner = Team.Id.NONE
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
	phase_ends_msec = Time.get_ticks_msec() + get_settings().round_seconds * 1000
	var registry := get_registry()
	if registry != null:
		for player in registry.get_players():
			(player.get_node("State") as PlayerState).actions_locked = false
	broadcast()
	queue_round_end_check()


func end_round(winning_team: int) -> void:
	round_phase = RoundPhase.ROUND_END
	round_winner = winning_team
	if Team.is_playable(winning_team):
		team_scores[winning_team] += 1
	var settings := get_settings()
	var red_score := team_scores[Team.Id.RED]
	var blue_score := team_scores[Team.Id.BLUE]
	match_decided = (
		red_score >= settings.rounds_to_win
		or blue_score >= settings.rounds_to_win
		or round_number >= settings.round_limit
	)
	if match_decided:
		match_winner = Team.Id.NONE
		if red_score > blue_score:
			match_winner = Team.Id.RED
		elif blue_score > red_score:
			match_winner = Team.Id.BLUE
	half_time = (
		not match_decided
		and settings.swap_sides_at_half
		and settings.round_limit > 1
		and round_number == floori(settings.round_limit / 2.0)
	)
	var delay := settings.round_end_seconds + (HALF_TIME_EXTRA_SECONDS if half_time else 0)
	phase_ends_msec = Time.get_ticks_msec() + delay * 1000
	broadcast()


func end_match() -> void:
	round_phase = RoundPhase.MATCH_END
	phase_ends_msec = 0
	director.finish_match(match_winner, "rounds")
	broadcast()


func tick(now_msec: int) -> void:
	if phase_ends_msec <= 0 or now_msec < phase_ends_msec:
		return
	match round_phase:
		RoundPhase.FREEZE:
			begin_live()
		RoundPhase.LIVE:
			end_round(get_time_out_winner())
		RoundPhase.ROUND_END:
			if match_decided:
				end_match()
			elif not start_round_if_ready():
				enter_warmup()


## When the timer runs out: the team with more players alive, or a draw.
func get_time_out_winner() -> int:
	var red_alive := count_alive(Team.Id.RED)
	var blue_alive := count_alive(Team.Id.BLUE)
	if red_alive > blue_alive:
		return Team.Id.RED
	if blue_alive > red_alive:
		return Team.Id.BLUE
	return Team.Id.NONE


func count_alive(team_id: int) -> int:
	var count := 0
	for peer_id in director.player_teams:
		if director.player_teams[peer_id] == team_id:
			count += 1
	return count


## Checks at the end of the frame, so players killed by the same blast die "at the same time".
func queue_round_end_check() -> void:
	if round_end_check_queued:
		return
	round_end_check_queued = true
	check_round_end.call_deferred()


func check_round_end() -> void:
	round_end_check_queued = false
	if round_phase != RoundPhase.FREEZE and round_phase != RoundPhase.LIVE:
		return
	var red_alive := count_alive(Team.Id.RED)
	var blue_alive := count_alive(Team.Id.BLUE)
	if red_alive > 0 and blue_alive > 0:
		return
	if red_alive == 0 and blue_alive == 0:
		end_round(Team.Id.NONE)
	elif red_alive == 0:
		end_round(Team.Id.BLUE)
	else:
		end_round(Team.Id.RED)


# --- Player events ------------------------------------------------------------------------------

## Late joiners go on the smaller team. They play now in warmup or freeze time, otherwise they
## spectate until the next round.
func on_player_joined(peer_id: int) -> bool:
	var team_id := assign_team(peer_id, 0)
	match round_phase:
		RoundPhase.WARMUP:
			spawn_or_remove_for_warmup(peer_id)
			if not start_round_if_ready():
				broadcast()
		RoundPhase.FREEZE:
			spawn_player_in_zone(peer_id, team_id, get_spawn_positions(team_id, 1)[0], true)
			broadcast()
		_:
			broadcast()
	return false


func on_player_eliminated(_peer_id: int, _team_id: int) -> void:
	queue_round_end_check()


func on_player_left(peer_id: int, _team_id: int, _was_in_play: bool) -> void:
	roster.erase(peer_id)
	pending_teams.erase(peer_id)
	queue_round_end_check()
	broadcast()


# --- Damage and kills ---------------------------------------------------------------------------

func can_damage(attacker_peer_id: int, victim_peer_id: int) -> bool:
	if attacker_peer_id <= 0 or attacker_peer_id == victim_peer_id or get_settings().friendly_fire:
		return true
	return not are_teammates(attacker_peer_id, victim_peer_id)


func get_kill_credit(killer_peer_id: int, victim_peer_id: int) -> int:
	if not are_teammates(killer_peer_id, victim_peer_id):
		return 1
	return -1 if get_settings().team_kill_penalty else 0


# --- World --------------------------------------------------------------------------------------

func get_registry() -> PlayerRegistry:
	return director.get_node_or_null("../World/Players") as PlayerRegistry


## The zone a team spawns in this half. Null when the map has none.
func get_spawn_zone(team_id: int) -> SpawnZone:
	for node in director.get_tree().get_nodes_in_group(SpawnZone.GROUP):
		var zone := node as SpawnZone
		if zone != null and get_zone_team(zone) == team_id:
			return zone
	return null


## The team spawning in a zone right now, after any half-time swap.
func get_zone_team(zone: SpawnZone) -> int:
	return Team.get_opponent(zone.team) if sides_swapped else int(zone.team)


func get_spawn_positions(team_id: int, count: int) -> Array[Vector3]:
	var zone := get_spawn_zone(team_id)
	if zone != null:
		return zone.get_spawn_positions(count)
	var registry := get_registry()
	if registry != null:
		return registry.get_distinct_spawn_positions(count)
	var positions: Array[Vector3] = []
	positions.resize(count)
	positions.fill(Vector3.ZERO)
	return positions


func spawn_player_in_zone(peer_id: int, team_id: int, spawn_position: Vector3, locked: bool) -> void:
	var registry := get_registry()
	if registry == null:
		return
	var player := registry.respawn_peer_at(peer_id, spawn_position)
	if player == null:
		return
	(player.get_node("State") as PlayerState).actions_locked = locked
	director.register_player(peer_id, team_id)


func remove_body(peer_id: int) -> void:
	director.player_teams.erase(peer_id)
	var registry := get_registry()
	if registry != null:
		registry.remove_player(peer_id)


## Grenades still flying or rolling from the last round. Smoke is cleared on each peer when the
## freeze time starts (see GameRoot).
func clear_round_leftovers() -> void:
	var grenades := director.get_node_or_null("../World/Grenades")
	if grenades == null:
		return
	for child in grenades.get_children():
		if child is Grenade:
			child.queue_free()


# --- State for clients --------------------------------------------------------------------------

func get_match_state() -> Dictionary:
	var settings := get_settings()
	var seconds_left := -1.0
	if phase_ends_msec > 0:
		seconds_left = maxf(float(phase_ends_msec - Time.get_ticks_msec()) / 1000.0, 0.0)
	return {
		"mode": int(get_mode_id()),
		"round_phase": int(round_phase),
		"round": round_number,
		"round_limit": settings.round_limit,
		"rounds_to_win": settings.rounds_to_win,
		"scores": [team_scores[Team.Id.RED], team_scores[Team.Id.BLUE]],
		"seconds_left": seconds_left,
		"round_winner": round_winner,
		"match_winner": match_winner,
		"half_time": half_time,
		"sides_swapped": sides_swapped,
		"roster": to_plain(roster),
		"pending_teams": to_plain(pending_teams),
	}


static func to_plain(source: Dictionary) -> Dictionary:
	var plain := {}
	plain.merge(source)
	return plain


func broadcast() -> void:
	director.broadcast_match_state()
