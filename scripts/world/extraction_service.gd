class_name ExtractionService
extends Node
## Server-side extraction points, team reservation, and countdown completion.

signal extraction_started(peer_id: int, point_id: String)
signal extraction_completed(peer_id: int, point_id: String)

const EXTRACTION_RADIUS := 3.0
const EXTRACTION_SECONDS := 5.0

@onready var _players: PlayerRegistry = get_node("../World/Players")
@onready var _match_director: MatchDirector = get_node("../MatchDirector")

var _points: Dictionary[String, Dictionary] = {}
var _pending: Dictionary[int, Dictionary] = {}


func register_point(point_id: String, world_position: Vector3) -> bool:
	if not multiplayer.is_server() or point_id.is_empty() or _points.has(point_id):
		return false
	_points[point_id] = {"position": world_position, "team_id": -1, "used": false}
	return true


@rpc("any_peer", "call_remote", "reliable")
func request_extraction(point_id: String) -> void:
	if multiplayer.is_server():
		_begin_extraction(multiplayer.get_remote_sender_id(), point_id)


func request_for_peer(peer_id: int, point_id: String) -> bool:
	if not multiplayer.is_server():
		return false
	return _begin_extraction(peer_id, point_id)


func _begin_extraction(peer_id: int, point_id: String) -> bool:
	if not _points.has(point_id) or _pending.has(peer_id):
		return false
	var player := _players.get_player(peer_id)
	if player == null:
		return false
	if (player.get_node("State") as PlayerState).status != PlayerState.LifeStatus.ALIVE:
		return false
	var point: Dictionary = _points[point_id]
	if point.used or player.global_position.distance_to(point.position) > EXTRACTION_RADIUS:
		return false
	var team_id := _match_director.get_team_for_player(peer_id)
	if team_id < 0 or (point.team_id >= 0 and point.team_id != team_id):
		return false
	point.team_id = team_id
	_pending[peer_id] = {"point_id": point_id, "time_left": EXTRACTION_SECONDS}
	extraction_started.emit(peer_id, point_id)
	return true


func _process(delta: float) -> void:
	if not multiplayer.is_server():
		return
	for peer_id in _pending.keys():
		var extraction: Dictionary = _pending[peer_id]
		var player := _players.get_player(peer_id)
		var point: Dictionary = _points[extraction.point_id]
		if player == null or player.global_position.distance_to(point.position) > EXTRACTION_RADIUS:
			_pending.erase(peer_id)
			continue
		extraction.time_left -= delta
		if extraction.time_left <= 0.0:
			point.used = true
			_match_director.mark_player_extracted(peer_id)
			extraction_completed.emit(peer_id, extraction.point_id)
			_players.remove_player(peer_id)
			_pending.erase(peer_id)
