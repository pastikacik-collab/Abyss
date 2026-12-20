class_name ItemStack
extends RefCounted
## One inventory entry as a value: what it is, how many, and per-item state (a gun's loaded
## rounds, ...) and its instance id. Used to move items between containers and the world without
## losing that state or identity.

var item_id: String = ""
var count: int = 0
var state: Dictionary = {}
## Which specific item this is (server-assigned, never reused; 0 = not assigned yet).
var instance_id: int = 0


func _init(
	stack_item_id: String = "", stack_count: int = 0, stack_state: Dictionary = {}, stack_instance_id: int = 0
) -> void:
	item_id = stack_item_id
	count = stack_count
	state = stack_state.duplicate(true)
	instance_id = stack_instance_id


func is_empty() -> bool:
	return item_id.is_empty() or count <= 0


func to_dictionary() -> Dictionary:
	return {"item_id": item_id, "count": count, "state": state.duplicate(true), "instance_id": instance_id}


static func from_dictionary(data: Dictionary) -> ItemStack:
	return ItemStack.new(
		String(data.get("item_id", "")),
		int(data.get("count", 0)),
		data.get("state", {}),
		int(data.get("instance_id", 0))
	)
