class_name Team
extends RefCounted
## Team ids, names and colours for team modes.

enum Id { NONE = -1, RED = 0, BLUE = 1 }

const RED_COLOR := Color("#d63a3a")
const BLUE_COLOR := Color("#3a6fd6")
const NEUTRAL_COLOR := Color("#9a9a9a")


static func is_playable(team_id: int) -> bool:
	return team_id == Id.RED or team_id == Id.BLUE


static func get_color(team_id: int) -> Color:
	match team_id:
		Id.RED:
			return RED_COLOR
		Id.BLUE:
			return BLUE_COLOR
	return NEUTRAL_COLOR


static func get_display_name(team_id: int) -> String:
	match team_id:
		Id.RED:
			return "Red"
		Id.BLUE:
			return "Blue"
	return "Spectator"


static func get_opponent(team_id: int) -> int:
	match team_id:
		Id.RED:
			return Id.BLUE
		Id.BLUE:
			return Id.RED
	return Id.NONE
