class_name GameMode
extends Node
## One kind of match. MatchDirector keeps the shared state (phase, players in play) and calls
## these hooks on the server; a mode decides teams, colours, who can hurt whom and who wins.
## The defaults here are neutral. SandboxMode and TeamDeathmatchMode override what they need.

var director: MatchDirector


func setup(owning_director: MatchDirector) -> void:
	director = owning_director


func get_settings() -> MatchSettings:
	return director.settings


func get_mode_id() -> MatchSettings.Mode:
	return MatchSettings.Mode.SANDBOX


## peer_ids: every connected player with a name, who should take part.
func on_match_started(_peer_ids: Array[int]) -> void:
	pass


## Server, about every 1/60 s: drives timers.
func tick(_now_msec: int) -> void:
	pass


## A named player joined. Return true to have GameRoot spawn them now; a mode that spawns
## players itself, or makes them wait, returns false.
func on_player_joined(_peer_id: int) -> bool:
	return true


## Everything clients need to draw this mode's HUD and scoreboard. Always has "mode".
func get_match_state() -> Dictionary:
	return {"mode": int(get_mode_id())}


## True when a player's team is chosen once and kept (team modes), not worked out per spawn.
func has_fixed_teams() -> bool:
	return false


## The sandbox's admin tools: respawn all, respawn self, random spawns.
func allows_playtest_controls() -> bool:
	return true


## Admin: puts a player on a team (Team.Id.NONE to spectate). False when the mode has no teams.
func set_player_team(_peer_id: int, _team_id: int) -> bool:
	return false


func shuffle_teams() -> bool:
	return false


## peer_id -> the team the player will play on next (a pending move already applied).
func get_next_teams() -> Dictionary:
	return {}


## Called when an admin restarts the match for a playtest; players in play were already cleared.
func on_match_reset() -> void:
	pass


## The team for a player who is about to spawn. slot is how many players are spawned already.
## Team modes remember the answer, so the same player always gets the same team back.
func assign_team(_peer_id: int, _slot: int) -> int:
	return 0


func get_team_for_player(peer_id: int) -> int:
	return int(director.player_teams.get(peer_id, Team.Id.NONE))


func get_player_color(peer_id: int, _team_id: int) -> Color:
	return PlayerRegistry.PLAYER_COLORS[absi(peer_id) % PlayerRegistry.PLAYER_COLORS.size()]


func on_player_registered(_peer_id: int, _team_id: int) -> void:
	pass


func on_player_eliminated(_peer_id: int, _team_id: int) -> void:
	pass


func on_player_extracted(_peer_id: int, _team_id: int) -> void:
	pass


## was_in_play is false when the player had already died or extracted, or never spawned.
func on_player_left(_peer_id: int, _team_id: int, _was_in_play: bool) -> void:
	pass


## attacker_peer_id is 0 for damage with no player behind it (bots, the zone).
func can_damage(_attacker_peer_id: int, _victim_peer_id: int) -> bool:
	return true


## How much a kill adds to the killer's kill count. Self-kills never reach this.
func get_kill_credit(_killer_peer_id: int, _victim_peer_id: int) -> int:
	return 1


## A named player killed another player (never a self-kill). credit: get_kill_credit()'s answer.
## source: what killed them (see CombatService.LAST_HIT_META), "" when not known.
func on_kill(_killer_peer_id: int, _victim_peer_id: int, _credit: int, _source: String = "") -> void:
	pass


## False when players start with nothing and buy their items (see TeamDeathmatchMode).
func gives_starting_loadout() -> bool:
	return true


## Server: a player asks to buy one purchase of an item. Returns "" when it went through, else
## why not. Modes without a shop refuse everything.
func handle_buy(_peer_id: int, _item_id: String) -> String:
	return "Nothing to buy in this mode"


func allows_bots() -> bool:
	return true


func has_extraction_and_zone() -> bool:
	return false
