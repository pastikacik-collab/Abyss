extends Node
## Server-side loot records, distance checks, and inventory transfer.

const PICKUP_DISTANCE := 2.5

@onready var players: PlayerRegistry = get_node("../World/Players")

var next_loot_id := 1
var loot: Dictionary[int, Dictionary] = {}


func spawn_loot(item_id: String, amount: int, world_position: Vector3) -> int:
	if not multiplayer.is_server() or item_id.is_empty() or amount <= 0:
		return -1
	var loot_id := next_loot_id
	next_loot_id += 1
	loot[loot_id] = {"item_id": item_id, "amount": amount, "position": world_position}
	return loot_id


@rpc("any_peer", "call_remote", "reliable")
func request_pickup(loot_id: int) -> void:
	if not multiplayer.is_server():
		return
	try_pickup(multiplayer.get_remote_sender_id(), loot_id)


func try_pickup(peer_id: int, loot_id: int) -> bool:
	if not loot.has(loot_id):
		return false
	var player := players.get_player(peer_id)
	if player == null:
		return false
	if (player.get_node("State") as PlayerState).status != PlayerState.LifeStatus.ALIVE:
		return false
	var loot_data: Dictionary = loot[loot_id]
	if player.global_position.distance_to(loot_data.position) > PICKUP_DISTANCE:
		return false
	var inventory := player.get_node("Inventory") as InventoryComponent
	if not inventory.add_item(loot_data.item_id, loot_data.amount):
		return false
	loot.erase(loot_id)
	return true
