class_name MatchSettings
extends Resource
## How the server runs a match. Travels between peers as a Dictionary (to_dict / from_dict);
## from_dict() clamps every value, so a client can never send the server something out of range.

enum Mode { SANDBOX, TEAM_DEATHMATCH, TIMED_DEATHMATCH }

## Server command-line argument that picks the mode at startup: --mode=sandbox, --mode=tdm or
## --mode=timed.
const MODE_ARG_PREFIX := "--mode="
## Server command-line argument that picks the map at startup: --map=zakopy or --map=mapa2.
const MAP_ARG_PREFIX := "--map="

@export var mode: Mode = Mode.SANDBOX
## The map the match is played on (an id from MapCatalog).
@export var map: String = MapCatalog.DEFAULT
@export_range(2, 100) var maximum_players: int = 30
## Sandbox only: players per team, filled in join order.
@export_range(1, 4) var team_size: int = 4

@export_group("Team Deathmatch")
@export_range(1, 30) var rounds_to_win: int = 8
## Never below rounds_to_win * 2 - 1, so one team can always reach rounds_to_win.
@export_range(1, 59) var round_limit: int = 15
@export_range(30, 600) var round_seconds: int = 115
@export_range(0, 30) var freeze_seconds: int = 10
@export_range(2, 15) var round_end_seconds: int = 5
@export var friendly_fire: bool = true
## A team kill takes a kill away from the killer instead of adding one.
@export var team_kill_penalty: bool = true
@export var auto_balance: bool = true
@export var swap_sides_at_half: bool = true

@export_group("Timed Deathmatch")
## How long a Timed Deathmatch lasts once the start countdown (freeze_seconds) is over.
@export_range(1, 60) var match_minutes: int = 10

@export_group("")
## Debugging aid: bullets leave a red trail and a small red sphere where they hit, for everyone.
@export var debug_projectiles: bool = false


func clamp_values() -> void:
	mode = clampi(mode, Mode.SANDBOX, Mode.TIMED_DEATHMATCH) as Mode
	map = MapCatalog.sanitize(map)
	maximum_players = clampi(maximum_players, 2, 100)
	team_size = clampi(team_size, 1, 4)
	rounds_to_win = clampi(rounds_to_win, 1, 30)
	round_limit = clampi(round_limit, rounds_to_win * 2 - 1, 59)
	round_seconds = clampi(round_seconds, 30, 600)
	freeze_seconds = clampi(freeze_seconds, 0, 30)
	round_end_seconds = clampi(round_end_seconds, 2, 15)
	match_minutes = clampi(match_minutes, 1, 60)


func to_dict() -> Dictionary:
	return {
		"mode": int(mode),
		"map": map,
		"maximum_players": maximum_players,
		"team_size": team_size,
		"rounds_to_win": rounds_to_win,
		"round_limit": round_limit,
		"round_seconds": round_seconds,
		"freeze_seconds": freeze_seconds,
		"round_end_seconds": round_end_seconds,
		"friendly_fire": friendly_fire,
		"team_kill_penalty": team_kill_penalty,
		"auto_balance": auto_balance,
		"swap_sides_at_half": swap_sides_at_half,
		"match_minutes": match_minutes,
		"debug_projectiles": debug_projectiles,
	}


## Builds clamped settings from untrusted data. Missing or wrongly typed values keep their defaults.
static func from_dict(data: Dictionary) -> MatchSettings:
	var settings := MatchSettings.new()
	settings.mode = _read_int(data, "mode", settings.mode) as Mode
	var map_value: Variant = data.get("map")
	settings.map = MapCatalog.sanitize(map_value if map_value is String else settings.map)
	settings.maximum_players = _read_int(data, "maximum_players", settings.maximum_players)
	settings.team_size = _read_int(data, "team_size", settings.team_size)
	settings.rounds_to_win = _read_int(data, "rounds_to_win", settings.rounds_to_win)
	settings.round_limit = _read_int(data, "round_limit", settings.round_limit)
	settings.round_seconds = _read_int(data, "round_seconds", settings.round_seconds)
	settings.freeze_seconds = _read_int(data, "freeze_seconds", settings.freeze_seconds)
	settings.round_end_seconds = _read_int(data, "round_end_seconds", settings.round_end_seconds)
	settings.friendly_fire = _read_bool(data, "friendly_fire", settings.friendly_fire)
	settings.team_kill_penalty = _read_bool(data, "team_kill_penalty", settings.team_kill_penalty)
	settings.auto_balance = _read_bool(data, "auto_balance", settings.auto_balance)
	settings.swap_sides_at_half = _read_bool(data, "swap_sides_at_half", settings.swap_sides_at_half)
	settings.match_minutes = _read_int(data, "match_minutes", settings.match_minutes)
	settings.debug_projectiles = _read_bool(data, "debug_projectiles", settings.debug_projectiles)
	settings.clamp_values()
	return settings


## The mode named by --mode= in args, or fallback when there is none or it is unknown.
static func mode_from_args(args: PackedStringArray, fallback: Mode) -> Mode:
	for argument in args:
		if not argument.begins_with(MODE_ARG_PREFIX):
			continue
		match argument.trim_prefix(MODE_ARG_PREFIX).strip_edges().to_lower():
			"sandbox":
				return Mode.SANDBOX
			"tdm", "team_deathmatch":
				return Mode.TEAM_DEATHMATCH
			"timed", "timed_deathmatch":
				return Mode.TIMED_DEATHMATCH
			_:
				push_warning("Unknown match mode in %s; keeping the default." % argument)
	return fallback


## The map named by --map= in args, or fallback when there is none or it is unknown.
static func map_from_args(args: PackedStringArray, fallback: String) -> String:
	for argument in args:
		if not argument.begins_with(MAP_ARG_PREFIX):
			continue
		var map_id := argument.trim_prefix(MAP_ARG_PREFIX).strip_edges().to_lower()
		if MapCatalog.has_map(map_id):
			return map_id
		push_warning("Unknown map in %s; keeping the default." % argument)
	return fallback


## Modes with Red and Blue teams, spawn zones and a team scoreboard.
static func is_team_mode(mode_id: int) -> bool:
	return mode_id == Mode.TEAM_DEATHMATCH or mode_id == Mode.TIMED_DEATHMATCH


static func _read_int(data: Dictionary, key: String, fallback: int) -> int:
	var value: Variant = data.get(key)
	if value is int:
		return value
	if value is float and is_finite(value):
		return roundi(value)
	return fallback


static func _read_bool(data: Dictionary, key: String, fallback: bool) -> bool:
	var value: Variant = data.get(key)
	return value if value is bool else fallback
