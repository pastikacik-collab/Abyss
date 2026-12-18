class_name GrenadeDirector
extends Node3D
## Server-side spawning of thrown grenades. The MultiplayerSpawner creates them on clients.

const GRENADE_SCENE: PackedScene = preload("res://scenes/weapons/frag_grenade.tscn")
const MAX_GRENADES := 32

@onready var spawner: MultiplayerSpawner = $MultiplayerSpawner

var next_grenade_id: int = 1


func _ready() -> void:
	spawner.spawn_function = create_grenade


func get_live_grenade_count() -> int:
	var count := 0
	for child in get_children():
		if child is Grenade and not child.is_queued_for_deletion():
			count += 1
	return count


## Server: spawns a live grenade. `ignored_body` (the thrower) can't collide with it.
func spawn_grenade(
	owner_peer_id: int,
	origin: Vector3,
	velocity: Vector3,
	fuse_remaining: float,
	definition: GrenadeDefinition,
	ignored_body: PhysicsBody3D = null,
	armed: bool = true
) -> Grenade:
	if not multiplayer.is_server() or definition == null or get_live_grenade_count() >= MAX_GRENADES:
		return null
	if not origin.is_finite() or not velocity.is_finite():
		return null
	var grenade_id := next_grenade_id
	next_grenade_id += 1
	var grenade := spawner.spawn({
		"grenade_id": grenade_id,
		"owner_peer_id": owner_peer_id,
		"position": origin,
		"velocity": velocity,
		"fuse_remaining": fuse_remaining,
		"definition_path": definition.resource_path,
		"armed": armed
	}) as Grenade
	if grenade == null:
		return null
	grenade.definition = definition
	if is_instance_valid(ignored_body):
		grenade.add_collision_exception_with(ignored_body)
	return grenade


func create_grenade(data: Variant) -> Node:
	var definition: GrenadeDefinition = null
	var definition_path := str(data.get("definition_path", ""))
	if definition_path.begins_with("res://") and ResourceLoader.exists(definition_path):
		definition = load(definition_path) as GrenadeDefinition
	var scene := definition.scene if definition != null and definition.scene != null else GRENADE_SCENE
	var grenade := scene.instantiate() as Grenade
	grenade.name = "Grenade_%d" % int(data.grenade_id)
	grenade.grenade_id = int(data.grenade_id)
	grenade.owner_peer_id = int(data.owner_peer_id)
	grenade.position = data.position
	grenade.linear_velocity = data.velocity
	grenade.fuse_remaining = float(data.fuse_remaining)
	grenade.definition = definition
	grenade.armed = bool(data.get("armed", true))
	return grenade
