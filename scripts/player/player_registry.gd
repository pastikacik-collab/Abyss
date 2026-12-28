class_name PlayerRegistry
extends Node3D
## Server-side player spawn/removal and peer-to-actor lookup.

const PLAYER_SCENE := preload("res://scenes/player/player.tscn")
const MAX_PLAYERS := 30
## Seconds an eliminated body stays visible before it is freed and despawned on clients.
const ELIMINATED_BODY_LIFETIME := 0.25
## Set on a player whose elimination or removal has started; such a body is never returned or reused.
const DESPAWNING_META := &"despawning"
const PLAYER_COLORS: Array[Color] = [
	Color("#e45757"), Color("#4d9de0"), Color("#f3a712"), Color("#55a868"),
	Color("#b279c2"), Color("#e17c55"), Color("#72b7b2"), Color("#d45087")
]

@onready var spawner: MultiplayerSpawner = $MultiplayerSpawner

var players_by_peer: Dictionary[int, CharacterBody3D] = {}
var spawn_random := RandomNumberGenerator.new()
## Server: what killed the player being eliminated right now (CombatService.LAST_HIT_META), read
## before the body goes, for the kill money.
var last_kill_source := ""


func _ready() -> void:
	spawner.spawn_function = create_player_from_spawn_data
	spawn_random.randomize()


func spawn_player(peer_id: int, player_name: String = "Player") -> bool:
	if not multiplayer.is_server() or players_by_peer.has(peer_id):
		return false
	if players_by_peer.size() >= MAX_PLAYERS:
		# Looked up at runtime so gameplay scripts compile without the autoload (headless tests).
		var session := get_node_or_null("/root/NetworkSession")
		if session != null:
			session.call("disconnect_peer", peer_id)
		return false
	var slot := players_by_peer.size()
	var angle := TAU * float(slot) / float(MAX_PLAYERS)
	var spawn_position := Vector3(cos(angle) * 3.0, 0.0, sin(angle) * 3.0)
	spawner.spawn(build_spawn_data(peer_id, player_name, slot, spawn_position))
	return true


## Spawn data for a new body. The match mode picks its team and colour; without a
## MatchDirector (bare tests), teams of four fill in join order.
func build_spawn_data(peer_id: int, player_name: String, slot: int, spawn_position: Vector3) -> Dictionary:
	var team_id := floori(float(slot) / 4.0)
	var color := PLAYER_COLORS[absi(peer_id) % PLAYER_COLORS.size()]
	var match_director := get_node_or_null("../../MatchDirector") as MatchDirector
	if match_director != null and match_director.mode != null:
		team_id = match_director.assign_team(peer_id, slot)
		color = match_director.get_player_color(peer_id, team_id)
	var starting_loadout := match_director == null or match_director.gives_starting_loadout()
	return {
		"peer_id": peer_id,
		"player_name": player_name,
		"team_id": team_id,
		"color": color,
		"position": spawn_position,
		"starting_loadout": starting_loadout,
	}


func remove_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	var player := get_player(peer_id)
	if is_instance_valid(player):
		mark_despawning(player)
		player.queue_free()


## Idempotent: only the first call for a living body records the kill, shows the
## elimination screen and schedules the despawn. Later hits on the body do nothing.
func eliminate_player(peer_id: int, killer_peer_id: int = 0) -> bool:
	if not multiplayer.is_server():
		return false
	var player := get_player(peer_id)
	if not is_instance_valid(player):
		return false
	last_kill_source = CombatService.get_last_hit_source(player)
	if player.has_meta(CombatService.LAST_HIT_META):
		player.remove_meta(CombatService.LAST_HIT_META)
	mark_despawning(player)
	var game_root := get_node_or_null("/root/GameRoot") as Node
	if game_root != null:
		game_root.call("record_player_elimination", killer_peer_id, peer_id)
	player.set("death_push", CharacterRig.get_push(get_player(killer_peer_id), player))
	player.call("disable_after_elimination")
	if game_root != null:
		game_root.call("notify_player_eliminated", peer_id)
	get_tree().create_timer(ELIMINATED_BODY_LIFETIME).timeout.connect(player.queue_free)
	return true


## Takes a body out of lookups and makes its hitboxes unhittable, ahead of freeing it.
func mark_despawning(player: CharacterBody3D) -> void:
	player.set_meta(DESPAWNING_META, true)
	var peer_id := int(player.get("peer_id"))
	if players_by_peer.get(peer_id) == player:
		players_by_peer.erase(peer_id)
	for hitbox in player.find_children("*", "Area3D", true, false):
		(hitbox as Area3D).collision_layer = 0


static func is_live_body(candidate: Variant) -> bool:
	if not is_instance_valid(candidate) or not candidate is Node:
		return false
	var node := candidate as Node
	return not node.is_queued_for_deletion() and not node.has_meta(DESPAWNING_META)


func get_player(peer_id: int) -> CharacterBody3D:
	var player: Variant = players_by_peer.get(peer_id)
	if is_live_body(player) and int(player.get("peer_id")) == peer_id:
		return player as CharacterBody3D
	players_by_peer.erase(peer_id)
	for child in get_children():
		if child is CharacterBody3D and is_live_body(child) and int(child.get("peer_id")) == peer_id:
			players_by_peer[peer_id] = child
			return child as CharacterBody3D
	return null


## Frees any despawning body still holding this peer's node name, so a new body
## can be spawned under the same name without a clash on server or clients.
func free_despawning_bodies(peer_id: int) -> void:
	for child in get_children():
		if (
			child is CharacterBody3D
			and is_instance_valid(child)
			and int(child.get("peer_id")) == peer_id
			and not is_live_body(child)
		):
			remove_child(child)
			child.queue_free()


func get_player_count() -> int:
	return get_players().size()


func get_players() -> Array[CharacterBody3D]:
	var result: Array[CharacterBody3D] = []
	for peer_id in players_by_peer.keys():
		var player: Variant = players_by_peer[peer_id]
		if not is_live_body(player):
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
		respawn_peer_at(unique_peer_ids[index], spawn_positions[index])


## Server: brings a peer's body back at full health with a fresh loadout at spawn_position,
## spawning a new body when they have none. A body that is kept gets its team and colour from
## the match mode again, so a player moved to the other team comes back in its colour.
func respawn_peer_at(peer_id: int, spawn_position: Vector3) -> CharacterBody3D:
	if not multiplayer.is_server():
		return null
	var player := get_player(peer_id)
	var match_director := get_node_or_null("../../MatchDirector") as MatchDirector
	if player != null and match_director != null and match_director.mode != null:
		var team_id := int(player.get("team_id"))
		if match_director.has_fixed_teams():
			team_id = match_director.get_team_for_player(peer_id)
		player.call("set_team_for_all", team_id, match_director.get_player_color(peer_id, team_id))
		player.set("gets_starting_loadout", match_director.gives_starting_loadout())
	if player == null:
		free_despawning_bodies(peer_id)
		var slot := get_players().size()
		var game_root := get_node_or_null("/root/GameRoot")
		var player_name := str(game_root.call("get_player_name", peer_id)) if game_root != null else "Player"
		var data := build_spawn_data(peer_id, player_name, slot, spawn_position)
		player = spawner.spawn(data) as CharacterBody3D
		if player != null:
			players_by_peer[peer_id] = player
	if player != null:
		player.call("synchronize_peer_identity", peer_id)
		player.call("reset_for_playtest", spawn_position)
	return player


func create_player_from_spawn_data(data: Variant) -> Node:
	var player := PLAYER_SCENE.instantiate() as CharacterBody3D
	player.name = "Player_%d" % int(data.peer_id)
	player.set("peer_id", int(data.peer_id))
	player.set("player_name", str(data.get("player_name", "Player")))
	player.set("team_id", int(data.team_id))
	player.set("player_color", data.color)
	player.set("gets_starting_loadout", bool(data.get("starting_loadout", true)))
	player.position = data.position
	players_by_peer[int(data.peer_id)] = player
	player.tree_exiting.connect(_on_player_tree_exiting.bind(int(data.peer_id), player), CONNECT_ONE_SHOT)
	return player


## Group of the player spawn points a map brings (sandbox and free-for-all spawns).
const SPAWN_GROUP := &"player_spawn"


## Marker3Ds under this node, then the loaded map's player spawn points.
func get_spawn_markers() -> Array[Marker3D]:
	var spawn_markers: Array[Marker3D] = []
	for child in find_children("*", "Marker3D", true, false):
		if child is Marker3D:
			spawn_markers.append(child)
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group(SPAWN_GROUP):
			if node is Marker3D and not spawn_markers.has(node) and not node.is_queued_for_deletion():
				spawn_markers.append(node as Marker3D)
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
