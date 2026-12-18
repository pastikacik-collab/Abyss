extends Node
## Server-side loot records, distance checks, and moving item stacks between the world and player
## inventories. A stack keeps its item state (a gun's loaded rounds) both ways.

const PICKUP_DISTANCE := 2.5

@onready var players: PlayerRegistry = get_node("../World/Players")

var next_loot_id := 1
## Loot id -> {"item_id", "amount", "state", "position"}.
var loot: Dictionary[int, Dictionary] = {}


func spawn_loot(item_id: String, amount: int, world_position: Vector3, state: Dictionary = {}) -> int:
	if not multiplayer.is_server() or item_id.is_empty() or amount <= 0:
		return -1
	var loot_id := next_loot_id
	next_loot_id += 1
	loot[loot_id] = {
		"item_id": item_id,
		"amount": amount,
		"state": state.duplicate(true),
		"position": world_position,
	}
	return loot_id


@rpc("any_peer", "call_remote", "reliable")
func request_pickup(loot_id: int) -> void:
	if not multiplayer.is_server():
		return
	try_pickup(multiplayer.get_remote_sender_id(), loot_id)


## Moves as much of the loot as fits into the player's inventory; the rest stays on the ground.
## Returns false if nothing was picked up.
func try_pickup(peer_id: int, loot_id: int) -> bool:
	if not loot.has(loot_id):
		return false
	var player := get_living_player(peer_id)
	if player == null:
		return false
	var loot_data: Dictionary = loot[loot_id]
	if player.global_position.distance_to(loot_data.position) > PICKUP_DISTANCE:
		return false
	var inventory := player.get_node("Inventory") as ItemContainer
	var added := inventory.add_item(loot_data.item_id, loot_data.amount, loot_data.get("state", {}))
	if added <= 0:
		return false
	inventory.flush_sync()
	if added >= int(loot_data.amount):
		loot.erase(loot_id)
	else:
		loot_data.amount = int(loot_data.amount) - added
	return true


@rpc("any_peer", "call_remote", "reliable")
func request_drop(slot: int) -> void:
	if not multiplayer.is_server():
		return
	drop_slot(multiplayer.get_remote_sender_id(), slot)


## Server: drops a whole inventory slot at the player's feet. Returns the loot id, or -1.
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
	return spawn_loot(stack.item_id, stack.count, player.global_position, stack.state)


func get_living_player(peer_id: int) -> CharacterBody3D:
	var player := players.get_player(peer_id)
	if player == null:
		return null
	if (player.get_node("State") as PlayerState).status != PlayerState.LifeStatus.ALIVE:
		return null
	return player
