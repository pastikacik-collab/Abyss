class_name InteractionService
extends Node
## Validates player interactions on the server.

const INTERACTION_DISTANCE := 3.5

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var bots: BotDirector = get_node("../World/Bots")
@onready var keypad: Node3D = get_node("../World/Warehouse/keypad")
@onready var notebook: Node3D = get_node("../World/Warehouse/notebook")
@onready var bot_spawn: Marker3D = get_node("../World/Warehouse/PracticeBotSpawn")
@onready var extraction_service: ExtractionService = get_node("../ExtractionService")


@rpc("any_peer", "call_remote", "reliable")
func request_interaction() -> void:
	if multiplayer.is_server():
		interact_for_peer(multiplayer.get_remote_sender_id())


func interact_for_peer(peer_id: int) -> bool:
	if not multiplayer.is_server():
		return false
	var player := players.get_player(peer_id)
	if player == null:
		return false
	if (player.get_node("State") as PlayerState).status != PlayerState.LifeStatus.ALIVE:
		return false

	var camera := player.get_node_or_null("Torso/Armature/Skeleton3D/head_bone/CameraHolder/Camera3D") as Camera3D
	if camera != null:
		var target := _get_aimed_interactable(player, camera)
		if target == keypad:
			return bots.spawn_practice_bot(bot_spawn.global_position) >= 0
		if target == notebook:
			return bots.spawn_notebook_bots(bot_spawn.global_position) > 0

	# Preserve the existing extraction interaction when E is pressed at its point.
	return extraction_service.request_for_peer(peer_id, "test_exit")


func _get_aimed_interactable(player: CharacterBody3D, camera: Camera3D) -> Node3D:
	var origin := camera.global_position
	var destination := origin - camera.global_basis.z * INTERACTION_DISTANCE
	var query := PhysicsRayQueryParameters3D.create(origin, destination)
	query.exclude = [player.get_rid()]
	query.collide_with_areas = true
	var hit := player.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var hit_node := hit.collider as Node
	if hit_node == null:
		return null
	if hit_node == keypad or keypad.is_ancestor_of(hit_node):
		return keypad
	if hit_node == notebook or notebook.is_ancestor_of(hit_node):
		return notebook
	return null
