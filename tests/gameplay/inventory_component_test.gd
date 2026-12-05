extends SceneTree

const INVENTORY_SCRIPT := preload("res://scripts/inventory/inventory_component.gd")


func _initialize() -> void:
	root.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	var inventory := INVENTORY_SCRIPT.new()
	root.add_child(inventory)
	inventory.maximum_slots = 1

	assert(inventory.add_item("ammo", 2))
	assert(inventory.add_item("ammo", 3))
	assert(not inventory.add_item("medkit", 1))
	assert(not inventory.remove_item("ammo", 6))
	assert(inventory.remove_item("ammo", 5))
	assert(not inventory.has_item("ammo"))
	print("Inventory rules passed.")
	quit()
