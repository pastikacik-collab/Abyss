class_name InventoryService
extends Node
## Server side of every inventory edit made in the inventory window: moving items within and
## between the equipment slots, the backpack and an open crate, dropping them, and who may edit which crate.
##
## A move request carries the complete proposed contents of every container it shows: the
## backpack and a crate as layouts (with the revision they were made against), the equipment slots
## ("hotbar") as one instance id per slot. The server takes each item's data from its own records, never from the
## request, and accepts only if every item it had is placed exactly once, every layout is valid,
## and the revisions match. Then it commits everything at once; otherwise nothing changes.
## Request ids make retries safe: the same id gets the same answer and is applied at most once.

## Client: the answer to a move or drop request.
signal move_result_received(request_id: int, accepted: bool, reason: String)
## Client: the server let us open (or took us out of) a crate.
signal crate_opened(crate: LootCrate)
signal crate_closed(crate_id: String)
signal crate_denied(crate_id: String)

const CRATE_REACH := 3.5
const LEASE_IDLE_SECONDS := 60.0
const LEASE_CHECK_SECONDS := 0.25
const REMEMBERED_REQUESTS := 32

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var loot_service: Node = get_node_or_null("../LootService")

## Server: crate id -> {"peer": int, "active_msec": int}.
var leases: Dictionary[String, Dictionary] = {}
## Server: peer -> {request id: {"accepted", "reason"}}, oldest first.
var request_results: Dictionary[int, Dictionary] = {}
var lease_check_seconds: float = 0.0
## Client: ids for our own requests.
var next_request_id: int = 1


func _ready() -> void:
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


## Where the crates are: World/LootCrates, else the LootCrates of the loaded map. Looked up
## each time, since the map can change.
func get_crates_root() -> Node:
	var root := get_node_or_null("../World/LootCrates")
	if root != null:
		return root
	var map_holder := get_node_or_null("../World/Map")
	if map_holder != null:
		for map in map_holder.get_children():
			if not map.is_queued_for_deletion() and map.has_node("LootCrates"):
				return map.get_node("LootCrates")
	return null


func get_crate(crate_id: String) -> LootCrate:
	var crates_root := get_crates_root()
	if crates_root == null or crate_id.is_empty():
		return null
	return crates_root.get_node_or_null(NodePath(crate_id)) as LootCrate


func get_living_player(peer_id: int) -> CharacterBody3D:
	var player := players.get_player(peer_id)
	if player == null or (player.get_node("State") as PlayerState).status != PlayerState.LifeStatus.ALIVE:
		return null
	return player


# --- Client side -------------------------------------------------------------------------------

## Sends a move. Returns its request id; the answer comes as move_result_received.
func send_move(proposals: Array) -> int:
	var request_id := take_request_id()
	if multiplayer.is_server():
		handle_move(multiplayer.get_unique_id(), request_id, proposals)
	else:
		request_move.rpc_id(1, request_id, proposals)
	return request_id


func send_drop(instance_id: int) -> int:
	var request_id := take_request_id()
	if multiplayer.is_server():
		handle_drop(multiplayer.get_unique_id(), request_id, instance_id)
	else:
		request_drop.rpc_id(1, request_id, instance_id)
	return request_id


func open_crate(crate_id: String) -> void:
	if multiplayer.is_server():
		handle_open_crate(multiplayer.get_unique_id(), crate_id)
	else:
		request_open_crate.rpc_id(1, crate_id)


func close_crate(crate_id: String) -> void:
	if multiplayer.is_server():
		handle_close_crate(multiplayer.get_unique_id(), crate_id)
	else:
		request_close_crate.rpc_id(1, crate_id)


func take_request_id() -> int:
	var request_id := next_request_id
	next_request_id += 1
	return request_id


@rpc("authority", "call_remote", "reliable")
func move_result(request_id: int, accepted: bool, reason: String) -> void:
	move_result_received.emit(request_id, accepted, reason)


@rpc("authority", "call_remote", "reliable")
func crate_open_result(crate_id: String, granted: bool) -> void:
	var crate := get_crate(crate_id)
	if granted and crate != null:
		crate_opened.emit(crate)
	else:
		crate_denied.emit(crate_id)


@rpc("authority", "call_remote", "reliable")
func crate_lease_ended(crate_id: String) -> void:
	crate_closed.emit(crate_id)


# --- Moves -------------------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func request_move(request_id: int, proposals: Array) -> void:
	if multiplayer.is_server():
		handle_move(multiplayer.get_remote_sender_id(), request_id, proposals)


## Server: checks, applies and answers one move request. Returns {"accepted", "reason"}.
func handle_move(peer_id: int, request_id: int, proposals: Array) -> Dictionary:
	var cached := get_remembered(peer_id, request_id)
	if not cached.is_empty():
		reply(peer_id, request_id, cached)
		return cached
	var result := apply_move(peer_id, proposals)
	remember(peer_id, request_id, result)
	if not bool(result.accepted):
		resync(peer_id)
	reply(peer_id, request_id, result)
	return result


func apply_move(peer_id: int, proposals: Array) -> Dictionary:
	var player := get_living_player(peer_id)
	if player == null:
		return refuse("you can't do that now")
	if proposals.is_empty():
		return refuse("nothing to move")
	var hotbar := player.get_node("Inventory") as ItemContainer
	var backpack := player.get_node_or_null("Backpack") as SpatialContainer
	## Every item in every touched container: instance id -> its data on the server.
	var pool: Dictionary[int, ItemStack] = {}
	## [{"container": SpatialContainer, "placements": Array}] for each touched layout.
	var layouts: Array[Dictionary] = []
	var hotbar_slots: Array = []
	var hotbar_touched := false
	var touched: Dictionary[String, bool] = {}
	var touched_crates: Array[String] = []

	for entry: Variant in proposals:
		if not entry is Dictionary:
			return refuse("bad request")
		var proposal: Dictionary = entry
		var kind := str(proposal.get("container", ""))
		var key := kind
		var container: SpatialContainer = null
		match kind:
			"backpack":
				container = backpack
			"crate":
				var crate_id := str(proposal.get("crate_id", ""))
				key = "crate:" + crate_id
				var crate := get_crate(crate_id)
				if crate == null or not holds_lease(peer_id, crate_id) or not is_in_reach(player, crate):
					return refuse("that crate isn't open for you")
				container = crate.storage
				touched_crates.append(crate_id)
			"hotbar":
				var slots: Variant = proposal.get("slots", [])
				if not slots is Array or (slots as Array).size() != hotbar.slots.size():
					return refuse("bad hotbar")
				for index in range(hotbar.slots.size()):
					if hotbar.get_slot_item(index).is_empty():
						continue
					var instance_id := hotbar.get_slot_instance_id(index)
					if instance_id <= 0 or pool.has(instance_id):
						return refuse("an item isn't ready to move yet")
					pool[instance_id] = hotbar.get_slot_stack(index)
				hotbar_slots = slots
				hotbar_touched = true
			_:
				return refuse("bad request")
		if touched.has(key):
			return refuse("a container is in the request twice")
		touched[key] = true
		if kind == "hotbar":
			continue
		if container == null:
			return refuse("no such container")
		if int(proposal.get("revision", -1)) != container.revision:
			return refuse("out of date")
		var placements: Variant = proposal.get("items", [])
		if not placements is Array:
			return refuse("bad request")
		for item in container.items:
			if pool.has(item.instance_id):
				return refuse("an item is in two places")
			pool[item.instance_id] = ItemStack.new(item.item_id, item.count, item.state, item.instance_id)
		layouts.append({"container": container, "placements": placements})

	# Every item the server has in these containers is placed exactly once, and nothing else is.
	var placed: Dictionary[int, bool] = {}
	for layout in layouts:
		for placement: Variant in layout.placements:
			if not placement is Dictionary:
				return refuse("bad request")
			var instance_id := int((placement as Dictionary).get("instance_id", 0))
			if not pool.has(instance_id) or placed.has(instance_id):
				return refuse("an item would be lost or copied")
			placed[instance_id] = true
	for index in range(hotbar_slots.size()):
		var instance_id := int(hotbar_slots[index])
		if instance_id == 0:
			continue
		if not pool.has(instance_id) or placed.has(instance_id):
			return refuse("an item would be lost or copied")
		if not ItemContainer.accepts_item(index, pool[instance_id].item_id):
			return refuse("that doesn't go in that slot")
		placed[instance_id] = true
	if placed.size() != pool.size():
		return refuse("an item would be lost or copied")

	# Build and check every new layout before changing anything.
	var new_layouts: Array[Array] = []
	for layout in layouts:
		var container: SpatialContainer = layout.container
		var new_items: Array[SpatialItem] = []
		for placement: Dictionary in layout.placements:
			var stack: ItemStack = pool[int(placement.instance_id)]
			new_items.append(SpatialItem.new(
				stack.instance_id, stack.item_id, stack.count, stack.state,
				Vector2i(int(placement.get("x", 0)), int(placement.get("y", 0))),
				int(placement.get("rot", 0))
			))
		var problem := container.validate_layout(new_items)
		if not problem.is_empty():
			return refuse(problem)
		new_layouts.append(new_items)

	# Commit.
	for index in range(layouts.size()):
		var container: SpatialContainer = layouts[index].container
		var new_items: Array[SpatialItem] = []
		new_items.assign(new_layouts[index])
		if not same_contents(container.items, new_items):
			container.replace_items(new_items)
	if hotbar_touched:
		for index in range(hotbar.slots.size()):
			var instance_id := int(hotbar_slots[index])
			if instance_id == 0:
				hotbar.clear_slot(index)
			else:
				var stack: ItemStack = pool[instance_id]
				hotbar.set_slot(index, stack.item_id, stack.count, stack.state, stack.instance_id)
	for crate_id in touched_crates:
		touch_lease(crate_id)
	flush_player(player)
	for crate_id in touched_crates:
		get_crate(crate_id).storage.flush_sync()
	return {"accepted": true, "reason": ""}


static func same_contents(current: Array[SpatialItem], proposed: Array[SpatialItem]) -> bool:
	if current.size() != proposed.size():
		return false
	for item in proposed:
		var match_found := false
		for existing in current:
			if existing.instance_id == item.instance_id:
				match_found = existing.same_placement(item)
				break
		if not match_found:
			return false
	return true


static func refuse(reason: String) -> Dictionary:
	return {"accepted": false, "reason": reason}


func flush_player(player: CharacterBody3D) -> void:
	(player.get_node("Inventory") as ItemContainer).flush_sync()
	var backpack := player.get_node_or_null("Backpack") as SpatialContainer
	if backpack != null:
		backpack.flush_sync()


## Server: after a refusal, send the player everything they can see again, in case their copy was
## out of date.
func resync(peer_id: int) -> void:
	if peer_id == multiplayer.get_unique_id():
		return
	var player := players.get_player(peer_id)
	if player != null:
		(player.get_node("Inventory") as ItemContainer).send_all_to(peer_id)
		var backpack := player.get_node_or_null("Backpack") as SpatialContainer
		if backpack != null:
			backpack.send_full_layout()
	for crate_id in leases:
		if int(leases[crate_id].peer) == peer_id:
			get_crate(crate_id).storage.send_full_layout()


func reply(peer_id: int, request_id: int, result: Dictionary) -> void:
	if peer_id == multiplayer.get_unique_id():
		# Deferred, so the caller has its request id before the answer arrives.
		move_result_received.emit.call_deferred(request_id, bool(result.accepted), str(result.reason))
	elif peer_id in multiplayer.get_peers():
		move_result.rpc_id(peer_id, request_id, bool(result.accepted), str(result.reason))


func get_remembered(peer_id: int, request_id: int) -> Dictionary:
	var results: Dictionary = request_results.get(peer_id, {})
	return results.get(request_id, {})


func remember(peer_id: int, request_id: int, result: Dictionary) -> void:
	if not request_results.has(peer_id):
		request_results[peer_id] = {}
	var results: Dictionary = request_results[peer_id]
	results[request_id] = result
	while results.size() > REMEMBERED_REQUESTS:
		results.erase(results.keys()[0])


# --- Drops -------------------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func request_drop(request_id: int, instance_id: int) -> void:
	if multiplayer.is_server():
		handle_drop(multiplayer.get_remote_sender_id(), request_id, instance_id)


## Server: puts one item from the hotbar, backpack or an open crate on the ground in front of the
## player, keeping its instance id.
func handle_drop(peer_id: int, request_id: int, instance_id: int) -> Dictionary:
	var cached := get_remembered(peer_id, request_id)
	if not cached.is_empty():
		reply(peer_id, request_id, cached)
		return cached
	var result := apply_drop(peer_id, instance_id)
	remember(peer_id, request_id, result)
	if not bool(result.accepted):
		resync(peer_id)
	reply(peer_id, request_id, result)
	return result


func apply_drop(peer_id: int, instance_id: int) -> Dictionary:
	var player := get_living_player(peer_id)
	if player == null or loot_service == null:
		return refuse("you can't do that now")
	var stack: ItemStack = null
	var hotbar := player.get_node("Inventory") as ItemContainer
	var slot := hotbar.find_instance(instance_id)
	if slot >= 0:
		stack = hotbar.take_stack(slot)
	var backpack := player.get_node_or_null("Backpack") as SpatialContainer
	if stack == null and backpack != null and backpack.get_item(instance_id) != null:
		var removed := backpack.remove_item(instance_id)
		stack = ItemStack.new(removed.item_id, removed.count, removed.state, removed.instance_id)
	if stack == null:
		for crate_id in leases:
			if int(leases[crate_id].peer) != peer_id:
				continue
			var crate := get_crate(crate_id)
			if crate != null and is_in_reach(player, crate) and crate.storage.get_item(instance_id) != null:
				var removed := crate.storage.remove_item(instance_id)
				stack = ItemStack.new(removed.item_id, removed.count, removed.state, removed.instance_id)
				crate.storage.flush_sync()
				touch_lease(crate_id)
				break
	if stack == null:
		return refuse("you don't have that item")
	flush_player(player)
	loot_service.spawn_loot(stack.item_id, stack.count, loot_service.get_drop_position(player), stack.state, stack.instance_id)
	return {"accepted": true, "reason": ""}


# --- Crate leases ------------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func request_open_crate(crate_id: String) -> void:
	if multiplayer.is_server():
		handle_open_crate(multiplayer.get_remote_sender_id(), crate_id)


## Server: lets the player edit the crate if they're alive, next to it, and nobody else is.
func handle_open_crate(peer_id: int, crate_id: String) -> bool:
	var player := get_living_player(peer_id)
	var crate := get_crate(crate_id)
	var granted := (
		player != null
		and crate != null
		and is_in_reach(player, crate)
		and (not leases.has(crate_id) or int(leases[crate_id].peer) == peer_id)
	)
	if granted:
		for held_id in leases.keys():
			if held_id != crate_id and int(leases[held_id].peer) == peer_id:
				release_crate(held_id, false)
		leases[crate_id] = {"peer": peer_id, "active_msec": Time.get_ticks_msec()}
		crate.storage.viewer_peer_id = peer_id
		crate.storage.send_full_layout()
	if peer_id == multiplayer.get_unique_id():
		if granted:
			crate_opened.emit.call_deferred(crate)
		else:
			crate_denied.emit.call_deferred(crate_id)
	elif peer_id in multiplayer.get_peers():
		crate_open_result.rpc_id(peer_id, crate_id, granted)
	return granted


@rpc("any_peer", "call_remote", "reliable")
func request_close_crate(crate_id: String) -> void:
	if multiplayer.is_server():
		handle_close_crate(multiplayer.get_remote_sender_id(), crate_id)


func handle_close_crate(peer_id: int, crate_id: String) -> void:
	if holds_lease(peer_id, crate_id):
		release_crate(crate_id, false)


func holds_lease(peer_id: int, crate_id: String) -> bool:
	return leases.has(crate_id) and int(leases[crate_id].peer) == peer_id


func touch_lease(crate_id: String) -> void:
	if leases.has(crate_id):
		leases[crate_id].active_msec = Time.get_ticks_msec()


func is_in_reach(player: CharacterBody3D, crate: LootCrate) -> bool:
	return player.global_position.distance_to(crate.global_position) <= CRATE_REACH


## Server: nobody edits the crate any more. `notify` tells the editor (their window closes).
func release_crate(crate_id: String, notify: bool) -> void:
	if not leases.has(crate_id):
		return
	var peer_id := int(leases[crate_id].peer)
	leases.erase(crate_id)
	var crate := get_crate(crate_id)
	if crate != null:
		crate.storage.viewer_peer_id = 0
	if not notify:
		return
	if peer_id == multiplayer.get_unique_id():
		crate_closed.emit(crate_id)
	elif peer_id in multiplayer.get_peers():
		crate_lease_ended.rpc_id(peer_id, crate_id)


## Server: ends leases whose editor died, walked away, went quiet or left.
func check_leases() -> void:
	var now := Time.get_ticks_msec()
	for crate_id in leases.keys():
		var lease: Dictionary = leases[crate_id]
		var peer_id := int(lease.peer)
		var player := get_living_player(peer_id)
		var crate := get_crate(crate_id)
		var connected := peer_id == multiplayer.get_unique_id() or peer_id in multiplayer.get_peers()
		if (
			player == null
			or crate == null
			or not connected
			or not is_in_reach(player, crate)
			or now - int(lease.active_msec) > int(LEASE_IDLE_SECONDS * 1000.0)
		):
			release_crate(crate_id, true)


func _process(delta: float) -> void:
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server() or leases.is_empty():
		return
	lease_check_seconds += delta
	if lease_check_seconds >= LEASE_CHECK_SECONDS:
		lease_check_seconds = 0.0
		check_leases()


func _on_peer_disconnected(peer_id: int) -> void:
	request_results.erase(peer_id)
	for crate_id in leases.keys():
		if int(leases[crate_id].peer) == peer_id:
			release_crate(crate_id, false)
