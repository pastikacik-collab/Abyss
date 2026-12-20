class_name SpatialContainer
extends Node
## A rectangular storage space (the backpack) holding items at free positions and rotations.
## The server owns it; the owning player gets a full copy whenever it changes. Every accepted
## change bumps `revision`.
##
## A layout is the whole list of items with their placements. A layout is valid when every item
## is at least 90% inside the container and no two items overlap (see SpatialGeometry).

signal layout_changed

@export var size_cm: Vector2 = Vector2(100.0, 50.0)

var items: Array[SpatialItem] = []
## Bumped by the server on every change and sent with the layout; a client only ever takes the
## server's number, so a move request can say which layout it was made against.
var revision: int = 0
## Who gets the layout: -1 = the parent's `peer_id` (a player's backpack); otherwise this peer
## (a loot crate's current editor, 0 = nobody).
var viewer_peer_id: int = -1
## Server: changed since the last flush_sync().
var dirty: bool = false


func get_item(instance_id: int) -> SpatialItem:
	for item in items:
		if item.instance_id == instance_id:
			return item
	return null


## A copy of every item, to edit without touching the confirmed layout.
func get_layout_copy() -> Array[SpatialItem]:
	var copies: Array[SpatialItem] = []
	for item in items:
		copies.append(item.copy())
	return copies


func validate_layout(layout: Array[SpatialItem]) -> String:
	return SpatialGeometry.validate(layout, size_cm)


## Adds an item where it already says it lies. Refused if the result would be invalid.
func add_item(item: SpatialItem) -> bool:
	if item == null or get_item(item.instance_id) != null:
		return false
	var layout := get_layout_copy()
	layout.append(item.copy())
	if not validate_layout(layout).is_empty():
		return false
	items.append(item.copy())
	mark_changed()
	return true


func remove_item(instance_id: int) -> SpatialItem:
	for index in range(items.size()):
		if items[index].instance_id == instance_id:
			var removed := items[index]
			items.remove_at(index)
			mark_changed()
			return removed
	return null


## Sets an item's count. 0 or less removes it.
func set_item_count(instance_id: int, count: int) -> bool:
	var item := get_item(instance_id)
	if item == null:
		return false
	if count <= 0:
		remove_item(instance_id)
		return true
	if item.count == count:
		return false
	item.count = count
	mark_changed()
	return true


func count_item(item_id: String) -> int:
	var total := 0
	for item in items:
		if item.item_id == item_id:
			total += item.count
	return total


## Takes up to `amount` units, last-added items first; emptied items are removed. Returns how
## many were taken.
func take_item(item_id: String, amount: int) -> int:
	if item_id.is_empty() or amount <= 0:
		return 0
	var taken := 0
	for index in range(items.size() - 1, -1, -1):
		if taken >= amount:
			break
		var item := items[index]
		if item.item_id != item_id:
			continue
		var moved := mini(item.count, amount - taken)
		taken += moved
		set_item_count(item.instance_id, item.count - moved)
	return taken


## Replaces every item's placement with the layout's. The layout must hold exactly the same
## items (by instance id) and be valid; nothing changes otherwise. Counts and state always come
## from this container, never from the layout. Returns "" on success, else why it was refused.
func apply_layout(layout: Array[SpatialItem]) -> String:
	if layout.size() != items.size():
		return "the layout has a different set of items"
	var placed: Array[SpatialItem] = []
	for proposed in layout:
		var current := get_item(proposed.instance_id) if proposed != null else null
		if current == null:
			return "the layout has a different set of items"
		var moved := current.copy()
		moved.position_mm = proposed.position_mm
		moved.rotation_ddeg = SpatialItem.normalize_rotation(proposed.rotation_ddeg)
		placed.append(moved)
	var problem := validate_layout(placed)
	if not problem.is_empty():
		return problem
	var changed := false
	for moved in placed:
		var current := get_item(moved.instance_id)
		if not current.same_placement(moved):
			current.position_mm = moved.position_mm
			current.rotation_ddeg = moved.rotation_ddeg
			changed = true
	if changed:
		mark_changed()
	return ""


func clear() -> void:
	if items.is_empty():
		return
	items.clear()
	mark_changed()


# --- Sync --------------------------------------------------------------------------------------

func is_authority() -> bool:
	return not is_inside_tree() or not multiplayer.has_multiplayer_peer() or multiplayer.is_server()


func mark_changed() -> void:
	if is_authority():
		revision += 1
		if is_inside_tree() and multiplayer.has_multiplayer_peer():
			dirty = true
	layout_changed.emit()


## Server: swaps in a whole new list of items (an accepted move). No checks here: the caller
## validated it.
func replace_items(new_items: Array[SpatialItem]) -> void:
	items.clear()
	for item in new_items:
		items.append(item.copy())
	mark_changed()


## Forgets a pending change without sending it.
func clear_dirty() -> void:
	dirty = false


func to_array() -> Array[Dictionary]:
	var data: Array[Dictionary] = []
	for item in items:
		data.append(item.to_dictionary())
	return data


## Server: sends the whole layout to the owner if it changed. Nobody else sees a backpack.
func flush_sync() -> void:
	if not dirty:
		return
	dirty = false
	send_full_layout()


func send_full_layout() -> void:
	if not is_inside_tree() or not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	var owner_peer := get_owner_peer_id()
	if owner_peer == multiplayer.get_unique_id() or not owner_peer in multiplayer.get_peers():
		return
	sync_layout.rpc_id(owner_peer, revision, to_array())


@rpc("authority", "call_remote", "reliable")
func sync_layout(server_revision: int, data: Array) -> void:
	if multiplayer.is_server():
		return
	items.clear()
	for entry in data:
		if entry is Dictionary:
			items.append(SpatialItem.from_dictionary(entry))
	revision = server_revision
	layout_changed.emit()


func get_owner_peer_id() -> int:
	if viewer_peer_id >= 0:
		return viewer_peer_id
	var owner_node := get_parent()
	return int(owner_node.get("peer_id")) if owner_node != null and "peer_id" in owner_node else 0
