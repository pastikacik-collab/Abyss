class_name InventoryComponent
extends Node
## Server-owned match inventory with a simple per-item slot limit.

signal inventory_changed(items: Dictionary)

@export_range(1, 100) var maximum_slots := 12

var _items: Dictionary[String, int] = {}


func add_item(item_id: String, amount: int = 1) -> bool:
	if not multiplayer.is_server() or item_id.is_empty() or amount <= 0:
		return false
	if not _items.has(item_id) and _items.size() >= maximum_slots:
		return false
	_items[item_id] = _items.get(item_id, 0) + amount
	inventory_changed.emit(_items.duplicate())
	return true


func remove_item(item_id: String, amount: int = 1) -> bool:
	if not multiplayer.is_server() or amount <= 0 or _items.get(item_id, 0) < amount:
		return false
	var remaining: int = _items[item_id] - amount
	if remaining == 0:
		_items.erase(item_id)
	else:
		_items[item_id] = remaining
	inventory_changed.emit(_items.duplicate())
	return true


func has_item(item_id: String, amount: int = 1) -> bool:
	return amount > 0 and _items.get(item_id, 0) >= amount


func get_items_snapshot() -> Dictionary[String, int]:
	return _items.duplicate()
