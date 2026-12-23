class_name InteractionService
extends Node
## Validates player interactions on the server, and tells the local player what F would do.
##
## F on ground loot is decided on the client (it knows what it's looking at) and sent as a
## pickup request for that loot id; the server checks it. Everything else goes through
## `request_interaction`, which the server resolves itself.

const INTERACTION_DISTANCE := 3.5
const CAMERA_PATH := ^"Torso/Armature/Skeleton3D/head_bone/CameraHolder/Camera3D"

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var bots: BotDirector = get_node("../World/Bots")
## The warehouse props of the loaded map; null on a map without them. Looked up each time,
## since the map can change.
var keypad: Node3D:
	get:
		return find_map_node(^"Warehouse/keypad") as Node3D
var notebook: Node3D:
	get:
		return find_map_node(^"Warehouse/notebook") as Node3D
var bot_spawn: Marker3D:
	get:
		return find_map_node(^"Warehouse/PracticeBotSpawn") as Marker3D
@onready var extraction_service: ExtractionService = get_node("../ExtractionService")
@onready var loot_service: Node = get_node_or_null("../LootService")
@onready var inventory_service: InventoryService = get_node_or_null("../InventoryService") as InventoryService


## Local player pressed F.
func interact_locally(player: CharacterBody3D) -> void:
	var target := get_aimed_target(player)
	var peer_id := int(player.get("peer_id"))
	if target.kind == "loot":
		if multiplayer.is_server():
			loot_service.handle_pickup_request(peer_id, int(target.loot_id))
		else:
			loot_service.request_pickup.rpc_id(1, int(target.loot_id))
	elif target.kind == "crate":
		if inventory_service != null:
			inventory_service.open_crate(str(target.crate_id))
	elif multiplayer.is_server():
		interact_for_peer(peer_id)
	else:
		request_interaction.rpc_id(1)


## What the player is aiming at that F would act on: {"kind": "loot"/"crate"/"keypad"/"notebook"
## or "", "loot_id", "crate_id", "action"}. "action" is the text shown next to the crosshair.
func get_aimed_target(player: CharacterBody3D) -> Dictionary:
	var none := {"kind": "", "loot_id": 0, "crate_id": "", "action": ""}
	if player == null or not player.is_inside_tree():
		return none
	var camera := player.get_node_or_null(CAMERA_PATH) as Camera3D
	if camera == null:
		return none
	var hit_node := _cast_interaction_ray(player, camera)
	if hit_node == null:
		return none
	if hit_node is GroundLoot:
		var loot_node := hit_node as GroundLoot
		if player.global_position.distance_to(loot_node.global_position) > loot_service.PICKUP_DISTANCE:
			return none
		return {"kind": "loot", "loot_id": loot_node.loot_id, "crate_id": "", "action": "Pick up %s" % loot_node.get_display_name()}
	if hit_node is LootCrate:
		var crate := hit_node as LootCrate
		if player.global_position.distance_to(crate.global_position) > InventoryService.CRATE_REACH:
			return none
		return {"kind": "crate", "loot_id": 0, "crate_id": crate.get_crate_id(), "action": "Open %s" % crate.display_name}
	var target := _classify(hit_node)
	if target != null and target == keypad:
		return {"kind": "keypad", "loot_id": 0, "crate_id": "", "action": "Spawn practice bot"}
	if target != null and target == notebook:
		return {"kind": "notebook", "loot_id": 0, "crate_id": "", "action": "Spawn bots"}
	return none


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

	var camera := player.get_node_or_null(CAMERA_PATH) as Camera3D
	if camera != null:
		var target := _get_aimed_interactable(player, camera)
		if target != null and target == keypad:
			return bots.spawn_practice_bot(bot_spawn.global_position) >= 0
		if target != null and target == notebook:
			return bots.spawn_notebook_bots(bot_spawn.global_position) > 0

	# Preserve the existing extraction interaction when F is pressed at its point.
	return extraction_service.request_for_peer(peer_id, "test_exit")


func _get_aimed_interactable(player: CharacterBody3D, camera: Camera3D) -> Node3D:
	return _classify(_cast_interaction_ray(player, camera))


func _cast_interaction_ray(player: CharacterBody3D, camera: Camera3D) -> Node:
	var origin := camera.global_position
	var destination := origin - camera.global_basis.z * INTERACTION_DISTANCE
	var query := PhysicsRayQueryParameters3D.create(origin, destination)
	query.exclude = [player.get_rid()]
	query.collide_with_areas = true
	var hit := player.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	return hit.collider as Node


## A node under World (as in tests), else under the loaded map at World/Map/<map>.
func find_map_node(path: NodePath) -> Node:
	var node := get_node_or_null(NodePath("../World/" + str(path)))
	if node != null:
		return node
	var map_holder := get_node_or_null("../World/Map")
	if map_holder != null:
		for map in map_holder.get_children():
			if not map.is_queued_for_deletion() and map.has_node(path):
				return map.get_node(path)
	return null


func _classify(hit_node: Node) -> Node3D:
	if hit_node == null:
		return null
	var keypad_node := keypad
	if keypad_node != null and (hit_node == keypad_node or keypad_node.is_ancestor_of(hit_node)):
		return keypad_node
	var notebook_node := notebook
	if notebook_node != null and (hit_node == notebook_node or notebook_node.is_ancestor_of(hit_node)):
		return notebook_node
	return null
