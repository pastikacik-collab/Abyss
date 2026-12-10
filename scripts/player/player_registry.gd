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
	var player := get_player(peer_id)
	if is_instance_valid(player):
		players_by_peer.erase(peer_id)
		player.queue_free()


func eliminate_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	var player := get_player(peer_id)
	if not is_instance_valid(player):
		return
	player.call("disable_after_elimination")
	var game_root := get_node_or_null("/root/GameRoot") as Node
	if game_root != null:
		game_root.call("notify_player_eliminated", peer_id)
	players_by_peer.erase(peer_id)
	get_tree().create_timer(0.25).timeout.connect(player.queue_free)


func get_player(peer_id: int) -> CharacterBody3D:
	var player: Variant = players_by_peer.get(peer_id)
	if is_instance_valid(player) and int(player.get("peer_id")) == peer_id:
		return player as CharacterBody3D
	players_by_peer.erase(peer_id)
	for child in get_children():
		if child is CharacterBody3D and int(child.get("peer_id")) == peer_id:
			players_by_peer[peer_id] = child
			return child as CharacterBody3D
	return null


func get_player_count() -> int:
	return get_players().size()


func get_players() -> Array[CharacterBody3D]:
	var result: Array[CharacterBody3D] = []
	for peer_id in players_by_peer.keys():
		var player: Variant = players_by_peer[peer_id]
		if not is_instance_valid(player):
			players_by_peer.erase(peer_id)
		else:
			result.append(player as CharacterBody3D)
	return result


func get_random_spawn_position() -> Vector3:
	var spawn_markers := get_spawn_markers()
	if not spawn_markers.is_empty():
		return spawn_markers[spawn_random.randi_range(0, spawn_markers.size() - 1)].global_position
	var angle := spawn_random.randf_range(0.0, TAU)
	return global_position + Vector3(cos(angle) * 3.0, 0.0, sin(angle) * 3.0)


func respawn_peers(peer_ids: Array[int]) -> void:
	if not multiplayer.is_server():
		return
	var unique_peer_ids: Array[int] = []
	for peer_id in peer_ids:
		if not unique_peer_ids.has(peer_id):
			unique_peer_ids.append(peer_id)
	var spawn_positions := get_distinct_spawn_positions(unique_peer_ids.size())
	for index in range(unique_peer_ids.size()):
		var peer_id := unique_peer_ids[index]
		var spawn_position: Vector3 = spawn_positions[index]
		var player := get_player(peer_id)
		if player == null:
			var slot := get_players().size()
			var data := {
				"peer_id": peer_id,
				"team_id": floori(float(slot) / 4.0),
				"color": PLAYER_COLORS[absi(peer_id) % PLAYER_COLORS.size()],
				"position": spawn_position
			}
			player = spawner.spawn(data) as CharacterBody3D
			if player != null:
				players_by_peer[peer_id] = player
		if player != null:
			player.call("synchronize_peer_identity", peer_id)
			player.call("reset_for_playtest", spawn_position)


func create_player_from_spawn_data(data: Variant) -> Node:
	var player := PLAYER_SCENE.instantiate() as CharacterBody3D
	player.name = "Player_%d" % int(data.peer_id)
	player.set("peer_id", int(data.peer_id))
	player.set("team_id", int(data.team_id))
	player.set("player_color", data.color)
	player.position = data.position
	players_by_peer[int(data.peer_id)] = player
	player.tree_exiting.connect(_on_player_tree_exiting.bind(int(data.peer_id), player), CONNECT_ONE_SHOT)
	return player


func get_spawn_markers() -> Array[Marker3D]:
	var spawn_markers: Array[Marker3D] = []
	for child in find_children("*", "Marker3D", true, false):
		if child is Marker3D:
			spawn_markers.append(child)
	return spawn_markers


func get_distinct_spawn_positions(count: int) -> Array[Vector3]:
	var positions: Array[Vector3] = []
	var spawn_markers := get_spawn_markers()
	spawn_markers.shuffle()
	var start_angle := spawn_random.randf_range(0.0, TAU)
	var fallback_radius := maxf(5.0, float(count) * 1.5)
	for index in range(count):
		if index < spawn_markers.size():
			positions.append(spawn_markers[index].global_position)
		else:
			var angle := start_angle + TAU * float(index) / float(maxi(count, 1))
			positions.append(global_position + Vector3(cos(angle) * fallback_radius, 0.0, sin(angle) * fallback_radius))
	return positions


func _on_player_tree_exiting(peer_id: int, player: CharacterBody3D) -> void:
	if players_by_peer.get(peer_id) == player:
		players_by_peer.erase(peer_id)
