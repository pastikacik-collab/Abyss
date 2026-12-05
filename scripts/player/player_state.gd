class_name PlayerState
extends Node
## Server-owned identity and lifecycle state, separate from the player visuals.

enum LifeStatus { ALIVE, INCAPACITATED, ELIMINATED, EXTRACTED }

var peer_id := 0
var team_id := 0
var status: LifeStatus = LifeStatus.ALIVE


func is_active() -> bool:
	return status == LifeStatus.ALIVE
