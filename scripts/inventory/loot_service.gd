extends Node
## Server-side loot records, distance checks, and moving items between the world and player
## inventories. An item keeps its count, state (a gun's loaded rounds) and instance id both ways.
##
## Every record also has a GroundLoot box under World/Loot, created on every peer (late joiners
## included) by that node's MultiplayerSpawner.

const PICKUP_DISTANCE := 2.5
## How far in front of the player a dropped item lands.
const DROP_FORWARD := 0.6
const GROUND_PROBE_UP := 1.0
const GROUND_PROBE_DOWN := 5.0

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var loot_root: Node3D = get_node_or_null("../World/Loot") as Node3D
@onready var spawner: MultiplayerSpawner = get_node_or_null("../World/Loot/MultiplayerSpawner") as MultiplayerSpawner

var next_loot_id := 1
## Instance ids for items that never had one (the starting loadout). Never reused.
var next_instance_id := 1
## Loot id -> {"item_id", "amount", "state", "position", "instance_id"}.
var loot: Dictionary[int, Dictionary] = {}


func _ready() -> void:
	if spawner != null:
		spawner.spawn_function = create_loot_node


func allocate_instance_id() -> int:
	var instance_id := next_instance_id
	next_instance_id += 1
	return instance_id


## Server: puts an item on the ground. `instance_id` 0 gives it a new one. Returns the loot id, or -1.
func spawn_loot(
	item_id: String, amount: int, world_position: Vector3, state: Dictionary = {}, instance_id: int = 0
) -> int:
	if not multiplayer.is_server() or item_id.is_empty() or amount <= 0:
		return -1
	if instance_id <= 0:
		instance_id = allocate_instance_id()
	var loot_id := next_loot_id
	next_loot_id += 1
	loot[loot_id] = {
		"item_id": item_id,
		"amount": amount,
		"state": state.duplicate(true),
		"position": world_position,
		"instance_id": instance_id,
	}
	if spawner != null and spawner.is_inside_tree():
		spawner.spawn({
			"loot_id": loot_id,
			"item_id": item_id,
			"instance_id": instance_id,
			"position": world_position,
		})
	return loot_id


func create_loot_node(data: Variant) -> Node:
	var node := GroundLoot.new()
	node.loot_id = int(data.loot_id)
	node.name = "Loot_%d" % node.loot_id
	node.item_id = str(data.item_id)
	node.instance_id = int(data.get("instance_id", 0))
	node.position = data.position
	return node


func get_loot_node(loot_id: int) -> GroundLoot:
	if loot_root == null:
		return null
	return loot_root.get_node_or_null("Loot_%d" % loot_id) as GroundLoot


## Server: takes a record off the ground, on every peer.
func remove_loot(loot_id: int) -> void:
	loot.erase(loot_id)
	var node := get_loot_node(loot_id)
	if node != null:
		node.get_parent().remove_child(node)
		node.queue_free()


@rpc("any_peer", "call_remote", "reliable")
func request_pickup(loot_id: int) -> void:
	if not multiplayer.is_server():
		return
	handle_pickup_request(multiplayer.get_remote_sender_id(), loot_id)


## Server: a player asked to pick something up. On failure the loot stays and jumps for them.
func handle_pickup_request(peer_id: int, loot_id: int) -> bool:
	if try_pickup(peer_id, loot_id):
		return true
	if loot.has(loot_id):
		if peer_id == multiplayer.get_unique_id():
			show_pickup_failed(loot_id)
		elif peer_id in multiplayer.get_peers():
			show_pickup_failed.rpc_id(peer_id, loot_id)
	return false


## The requester's pickup failed: make the box jump. No text.
@rpc("authority", "call_remote", "reliable")
func show_pickup_failed(loot_id: int) -> void:
	var node := get_loot_node(loot_id)
	if node != null:
		node.play_jump()


## Server: moves the whole item into the player's first empty hotbar slot, unmerged. If there is
## none it stays on the ground. Returns false if nothing was picked up.
func try_pickup(peer_id: int, loot_id: int) -> bool:
	if not multiplayer.is_server() or not loot.has(loot_id):
		return false
	var player := get_living_player(peer_id)
	if player == null:
		return false
	var loot_data: Dictionary = loot[loot_id]
	if player.global_position.distance_to(loot_data.position) > PICKUP_DISTANCE:
		return false
	var inventory := player.get_node("Inventory") as ItemContainer
	var stack := ItemStack.new(
		loot_data.item_id, int(loot_data.amount), loot_data.get("state", {}), int(loot_data.get("instance_id", 0))
	)
	if inventory.add_to_free_hotbar_slot(stack) == -1:
		return false
	inventory.flush_sync()
	remove_loot(loot_id)
	return true


@rpc("any_peer", "call_remote", "reliable")
func request_drop(slot: int) -> void:
	if not multiplayer.is_server():
		return
	drop_slot(multiplayer.get_remote_sender_id(), slot)


## Server: drops a whole inventory slot just in front of the player, on the ground. Returns the
## loot id, or -1.
func drop_slot(peer_id: int, slot: int) -> int:
	if not multiplayer.is_server():
		return -1
	var player := get_living_player(peer_id)
	if player == null:
		return -1
	var inventory := player.get_node("Inventory") as ItemContainer
	var stack := inventory.take_stack(slot)
	if stack == null:
		return -1
	inventory.flush_sync()
	var forward := -player.global_basis.z
	forward.y = 0.0
	var drop_position := player.global_position + forward.normalized() * DROP_FORWARD if forward.length() > 0.01 else player.global_position
	drop_position = find_ground(drop_position, [player.get_rid()])
	return spawn_loot(stack.item_id, stack.count, drop_position, stack.state, stack.instance_id)


## The ground under a point (or the point itself if there's nothing within reach).
func find_ground(world_position: Vector3, exclude: Array[RID] = []) -> Vector3:
	var world := players.get_world_3d() if players != null and players.is_inside_tree() else null
	if world == null:
		return world_position
	var query := PhysicsRayQueryParameters3D.create(
		world_position + Vector3.UP * GROUND_PROBE_UP, world_position + Vector3.DOWN * GROUND_PROBE_DOWN
	)
	query.exclude = exclude
	var hit := world.direct_space_state.intersect_ray(query)
	return hit.position if not hit.is_empty() else world_position


func get_living_player(peer_id: int) -> CharacterBody3D:
	var player := players.get_player(peer_id)
	if player == null:
		return null
	if (player.get_node("State") as PlayerState).status != PlayerState.LifeStatus.ALIVE:
		return null
	return player
