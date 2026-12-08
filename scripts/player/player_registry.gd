class_name PlayerRegistry
extends Node3D
## Server-side player spawn/removal and peer-to-actor lookup.

const PLAYER_SCENE := preload("res://scenes/player/player.tscn")
const MAX_PLAYERS := 30
const PLAYER_COLORS: Array[Color] = [
	Color("#e45757"), Color("#4d9de0"), Color("#f3a712"), Color("#55a868"),
	Color("#b279c2"), Color("#e17c55"), Color("#72b7b2"), Color("#d45087")
]

@onready var spawner: MultiplayerSpawner = $MultiplayerSpawner

var players_by_peer: Dictionary[int, CharacterBody3D] = {}
var spawn_random := RandomNumberGenerator.new()


func _ready() -> void:
	spawner.spawn_function = create_player_from_spawn_data
	spawn_random.randomize()


func spawn_player(peer_id: int) -> bool:
	if not multiplayer.is_server() or players_by_peer.has(peer_id):
		return false
	if players_by_peer.size() >= MAX_PLAYERS:
		NetworkSession.disconnect_peer(peer_id)
		return false
	var slot := players_by_peer.size()
	var angle := TAU * float(slot) / float(MAX_PLAYERS)
	var spawn_position := Vector3(cos(angle) * 3.0, 0.0, sin(angle) * 3.0)
	var color := PLAYER_COLORS[absi(peer_id) % PLAYER_COLORS.size()]
	spawner.spawn({
		"peer_id": peer_id,
		"team_id": floori(float(slot) / 4.0),
		"color": color,
		"position": spawn_position
	})
	return true


func remove_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	var player: CharacterBody3D = players_by_peer.get(peer_id)
	if is_instance_valid(player):
		players_by_peer.erase(peer_id)
		player.queue_free()


func eliminate_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	var player: CharacterBody3D = players_by_peer.get(peer_id)
	if not is_instance_valid(player):
		return
	player.call("disable_after_elimination")
	var game_root := get_node_or_null("/root/GameRoot") as Node
	if game_root != null:
		game_root.call("notify_player_eliminated", peer_id)
	players_by_peer.erase(peer_id)
	get_tree().create_timer(0.25).timeout.connect(player.queue_free)


func get_player(peer_id: int) -> CharacterBody3D:
	return players_by_peer.get(peer_id)


func get_player_count() -> int:
	return players_by_peer.size()


func get_players() -> Array[CharacterBody3D]:
	var result: Array[CharacterBody3D] = []
	for player in players_by_peer.values():
		if is_instance_valid(player):
			result.append(player)
	return result


func get_random_spawn_position() -> Vector3:
	var spawn_markers: Array[Marker3D] = []
	for child in find_children("*", "Marker3D", true, false):
		if child is Marker3D:
			spawn_markers.append(child)
	if not spawn_markers.is_empty():
		return spawn_markers[spawn_random.randi_range(0, spawn_markers.size() - 1)].global_position
	var angle := spawn_random.randf_range(0.0, TAU)
	return global_position + Vector3(cos(angle) * 3.0, 0.0, sin(angle) * 3.0)


func respawn_peers(peer_ids: Array[int]) -> void:
	if not multiplayer.is_server():
		return
	for peer_id in peer_ids:
		var player := get_player(peer_id)
		if player == null:
			var slot := players_by_peer.size()
			var data := {
				"peer_id": peer_id,
				"team_id": floori(float(slot) / 4.0),
				"color": PLAYER_COLORS[absi(peer_id) % PLAYER_COLORS.size()],
				"position": get_random_spawn_position()
			}
			spawner.spawn(data)
			player = get_player(peer_id)
		if player != null:
			player.call("reset_for_playtest", get_random_spawn_position())


func create_player_from_spawn_data(data: Variant) -> Node:
	var player := PLAYER_SCENE.instantiate() as CharacterBody3D
	player.name = "Player_%d" % int(data.peer_id)
	player.set("peer_id", int(data.peer_id))
	player.set("team_id", int(data.team_id))
	player.set("player_color", data.color)
	player.position = data.position
	players_by_peer[int(data.peer_id)] = player
	return player
