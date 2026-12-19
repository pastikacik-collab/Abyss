class_name MatchDirector
extends Node
## Server-side owner of the match: its phase, which players are in play, and the active GameMode.
## Gameplay code reports events here; the mode decides teams, damage rules and who wins.

signal phase_changed(new_phase: Phase)
signal match_finished(winning_team_id: int, reason: String)
signal mode_changed(new_mode: GameMode)
## Server: a match (re)started. GameRoot resets kills and deaths.
signal match_started
## Every peer: the server sent a new match state (see GameMode.get_match_state).
signal match_state_changed(state: Dictionary)

enum Phase { LOBBY, IN_PROGRESS, COMPLETE }

@export var settings: MatchSettings

var phase: Phase = Phase.LOBBY
var mode: GameMode
## Players alive in the current match, by team. Eliminated, extracted and departed players leave it.
var player_teams: Dictionary[int, int] = {}
## Every peer: the last match state from the server, and when it arrived (Time.get_ticks_msec()).
var match_state: Dictionary = {"mode": int(MatchSettings.Mode.SANDBOX)}
var match_state_received_msec := 0


func _ready() -> void:
	if settings == null:
		settings = MatchSettings.new()
	if mode == null:
		set_mode(settings.mode)


## Replaces the active mode. Only before the match starts; returns false otherwise.
func set_mode(mode_id: MatchSettings.Mode) -> bool:
	if phase != Phase.LOBBY:
		return false
	settings.mode = mode_id
	if mode != null:
		if mode.get_mode_id() == mode_id:
			return true
		remove_child(mode)
		mode.queue_free()
	mode = create_mode(mode_id)
	mode.name = "Mode"
	mode.setup(self)
	add_child(mode)
	mode_changed.emit(mode)
	return true


static func create_mode(mode_id: MatchSettings.Mode) -> GameMode:
	match mode_id:
		MatchSettings.Mode.TEAM_DEATHMATCH:
			return TeamDeathmatchMode.new()
		MatchSettings.Mode.TIMED_DEATHMATCH:
			return TimedDeathmatchMode.new()
	return SandboxMode.new()


## peer_ids: the connected, named players taking part.
func start_match(peer_ids: Array[int] = []) -> bool:
	if not multiplayer.is_server() or phase != Phase.LOBBY:
		return false
	phase = Phase.IN_PROGRESS
	phase_changed.emit(phase)
	match_started.emit()
	mode.on_match_started(peer_ids)
	return true


## Server: back to the lobby with new settings and their mode, ready for start_match().
## Keeps the mode (and its teams) when the mode doesn't change.
func prepare_match(new_settings: MatchSettings) -> void:
	if not multiplayer.is_server():
		return
	phase = Phase.LOBBY
	player_teams.clear()
	var mode_id := new_settings.mode
	settings = new_settings
	set_mode(mode_id)


func _physics_process(_delta: float) -> void:
	if mode != null and multiplayer.has_multiplayer_peer() and multiplayer.is_server():
		mode.tick(Time.get_ticks_msec())


func finish_match(winning_team_id: int, reason: String) -> void:
	if phase == Phase.COMPLETE:
		return
	phase = Phase.COMPLETE
	phase_changed.emit(phase)
	match_finished.emit(winning_team_id, reason)


func reset_for_playtest() -> void:
	if not multiplayer.is_server():
		return
	phase = Phase.IN_PROGRESS
	player_teams.clear()
	mode.on_match_reset()
	phase_changed.emit(phase)


## Puts a spawned player in play. With no team given, the mode picks one.
func register_player(peer_id: int, team_id: int = -1) -> void:
	if not multiplayer.is_server() or phase == Phase.COMPLETE:
		return
	if team_id < 0:
		team_id = mode.assign_team(peer_id, player_teams.size())
	player_teams[peer_id] = team_id
	mode.on_player_registered(peer_id, team_id)


## A player disconnected.
func remove_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	var team_id := get_team_for_player(peer_id)
	var was_in_play := player_teams.erase(peer_id)
	mode.on_player_left(peer_id, team_id, was_in_play)


func eliminate_player(peer_id: int) -> void:
	if not multiplayer.is_server() or not player_teams.has(peer_id):
		return
	var team_id: int = player_teams[peer_id]
	player_teams.erase(peer_id)
	mode.on_player_eliminated(peer_id, team_id)


func mark_player_extracted(peer_id: int) -> void:
	if not multiplayer.is_server() or not player_teams.has(peer_id):
		return
	var team_id: int = player_teams[peer_id]
	player_teams.erase(peer_id)
	mode.on_player_extracted(peer_id, team_id)


## A named player connected. True when GameRoot should spawn them now.
func on_player_joined(peer_id: int) -> bool:
	if not multiplayer.is_server():
		return false
	return mode.on_player_joined(peer_id)


func set_player_team(peer_id: int, team_id: int) -> bool:
	return multiplayer.is_server() and mode.set_player_team(peer_id, team_id)


func shuffle_teams() -> bool:
	return multiplayer.is_server() and mode.shuffle_teams()


func get_next_teams() -> Dictionary:
	return mode.get_next_teams()


func has_fixed_teams() -> bool:
	return mode.has_fixed_teams()


func allows_playtest_controls() -> bool:
	return mode.allows_playtest_controls()


## Server: sends the mode's state to every peer (and to itself).
func broadcast_match_state() -> void:
	if multiplayer.has_multiplayer_peer() and multiplayer.is_server():
		receive_match_state.rpc(build_match_state())


## The mode's state plus match-wide options every peer needs.
func build_match_state() -> Dictionary:
	var state := mode.get_match_state()
	state["debug_projectiles"] = settings.debug_projectiles
	return state


## Server: turns the debug bullet trails on or off for everyone, without restarting the match.
func set_debug_projectiles(enabled: bool) -> void:
	if not multiplayer.is_server():
		return
	settings.debug_projectiles = enabled
	broadcast_match_state()


## True when bullets should draw debug trails and impact spheres (from the server's state).
func is_debug_projectiles_on() -> bool:
	return bool(match_state.get("debug_projectiles", false))


## Server: sends the state to one peer, e.g. a player who just joined.
func send_match_state_to(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	if peer_id == multiplayer.get_unique_id():
		receive_match_state(build_match_state())
	elif multiplayer.get_peers().has(peer_id):
		receive_match_state.rpc_id(peer_id, build_match_state())


@rpc("authority", "call_local", "reliable")
func receive_match_state(state: Dictionary) -> void:
	match_state = state
	match_state_received_msec = Time.get_ticks_msec()
	match_state_changed.emit(state)


## Every peer: seconds left in the current phase, counted down since the state arrived. -1 if none.
func get_phase_seconds_left() -> float:
	var seconds := float(match_state.get("seconds_left", -1.0))
	if seconds < 0.0:
		return -1.0
	return maxf(seconds - float(Time.get_ticks_msec() - match_state_received_msec) / 1000.0, 0.0)


func is_team_mode_state() -> bool:
	return MatchSettings.is_team_mode(int(match_state.get("mode", MatchSettings.Mode.SANDBOX)))


## Every peer: dead players come straight back instead of waiting for the next round.
func is_instant_respawn_state() -> bool:
	return bool(match_state.get("instant_respawn", false))


func get_team_for_player(peer_id: int) -> int:
	return mode.get_team_for_player(peer_id)


func assign_team(peer_id: int, slot: int) -> int:
	return mode.assign_team(peer_id, slot)


func get_player_color(peer_id: int, team_id: int) -> Color:
	return mode.get_player_color(peer_id, team_id)


func can_damage(attacker_peer_id: int, victim_peer_id: int) -> bool:
	return mode.can_damage(attacker_peer_id, victim_peer_id)


func get_kill_credit(killer_peer_id: int, victim_peer_id: int) -> int:
	return mode.get_kill_credit(killer_peer_id, victim_peer_id)


## Server: a named player killed another. credit is what get_kill_credit() gave the killer.
func record_kill(killer_peer_id: int, victim_peer_id: int, credit: int) -> void:
	if multiplayer.is_server():
		mode.on_kill(killer_peer_id, victim_peer_id, credit)


func allows_bots() -> bool:
	return mode.allows_bots()


func has_extraction_and_zone() -> bool:
	return mode.has_extraction_and_zone()
