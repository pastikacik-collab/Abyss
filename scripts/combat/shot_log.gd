class_name ShotLog
extends RefCounted
## Server: counts the shots clients sent and prints why any of them was refused, so a playtest shows
## whether hits were lost to refused shots or to misses.

enum Refusal {
	NONE,
	BAD_REQUEST,
	NOT_ALIVE,
	NOT_EQUIPPED,
	SWITCHING,
	TOO_MANY_PROJECTILES,
	MUZZLE_TOO_FAR,
	RELOADING,
	EMPTY,
	TOO_FAST,
}

## Most often one peer's refused shots are printed; the ones in between only count.
const PRINT_INTERVAL_MSEC := 250

var sent: Dictionary[int, int] = {}
var refused: Dictionary[int, int] = {}
var next_print_msec: Dictionary[int, int] = {}


func count_shot(peer_id: int) -> void:
	sent[peer_id] = sent.get(peer_id, 0) + 1


## Call after count_shot. network describes the connection. Returns the printed line, "" when it
## came too soon after the last.
func count_refusal(peer_id: int, weapon_name: String, reason: Refusal, network: String, now_msec: int) -> String:
	refused[peer_id] = refused.get(peer_id, 0) + 1
	if now_msec < next_print_msec.get(peer_id, 0):
		return ""
	next_print_msec[peer_id] = now_msec + PRINT_INTERVAL_MSEC
	var line := "Shot refused: %s, peer %d, %s (%s; %d of %d shots refused)" % [
		get_reason_name(reason), peer_id, weapon_name, network, refused[peer_id], sent.get(peer_id, 0)
	]
	print(line)
	return line


func forget_peer(peer_id: int) -> void:
	sent.erase(peer_id)
	refused.erase(peer_id)
	next_print_msec.erase(peer_id)


static func get_reason_name(reason: Refusal) -> String:
	return str(Refusal.find_key(reason)).to_lower().replace("_", " ")
