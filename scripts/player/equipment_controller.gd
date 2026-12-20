class_name EquipmentController
extends Node
## Turns the hotbar (the first slots of the player's inventory) into held items. For each slot whose item has an equip_scene it keeps
## one Equippable instance (named by slot and item, so every peer gets the same node path for its
## RPCs), shows the selected one, and routes the owning player's input to it. Also owns the
## starting loadout.

signal equipped_changed(equippable: Equippable)

## The server accepts use this much before its own switch timer ends, since the owner's switch
## started a little earlier on their machine.
const SWITCH_SERVER_GRACE_MSEC := 100
## Grid spacing when looking for a free spot in the backpack for a bought item.
const BACKPACK_SEARCH_STEP_CM := 2.5

## Mount for gun models (rotated/scaled to the hand's grip).
@export var grip_mount_path: NodePath = ^"../Torso/Armature/Skeleton3D/left_hand_bone/Weapon"
## Mount for small items held directly in the hand.
@export var hand_mount_path: NodePath = ^"../Torso/Armature/Skeleton3D/left_hand_bone"

var player: CharacterBody3D
var inventory: ItemContainer
## The spatial backpack (null on bodies without one).
var backpack: SpatialContainer
var grip_mount: Node3D
var hand_mount: Node3D
## Slot index -> live instance for that slot's item.
var equippables: Dictionary[int, Equippable] = {}
var current: Equippable
var right_button_was_down: bool = false
var initialized: bool = false
## Seconds to bring out another item before it can be used. Spawning with it in hand is instant.
@export_range(0.0, 3.0, 0.05, "suffix:s") var switch_seconds: float = 0.5
## Time (ticks msec) the item being brought out becomes usable.
var switch_done_msec: int = 0


## Called by the player once its nodes are ready.
func initialize() -> void:
	if initialized:
		return
	initialized = true
	player = get_parent() as CharacterBody3D
	inventory = player.get_node("Inventory") as ItemContainer
	backpack = player.get_node_or_null("Backpack") as SpatialContainer
	grip_mount = get_node_or_null(grip_mount_path) as Node3D
	hand_mount = get_node_or_null(hand_mount_path) as Node3D
	if gets_starting_loadout():
		give_starting_loadout()
	# Every peer built the same hotbar; nothing to send.
	inventory.clear_dirty()
	if backpack != null:
		backpack.clear_dirty()
	# Only the server knows the backpack and the items' instance ids. The owner asks for them once
	# this player exists on their side.
	if not multiplayer.is_server() and int(player.get("peer_id")) == multiplayer.get_unique_id():
		request_owner_sync.rpc_id(1)
	inventory.slots_changed.connect(_on_slots_changed)
	inventory.selected_slot_changed.connect(_on_selected_slot_changed)
	inventory.slot_state_replaced.connect(_on_slot_state_replaced)
	refresh()
	finish_switch()


func get_current() -> Equippable:
	return current


func get_equippable(slot: int) -> Equippable:
	return equippables.get(slot) as Equippable


func get_equipped_weapon() -> Firearm:
	return current as Firearm


func current_supports_ads() -> bool:
	return current != null and current.supports_ads()


## True once the item in hand has finished coming out. The server passes grace_msec.
func is_switch_done(now_msec: int = -1, grace_msec: int = 0) -> bool:
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	return now_msec + grace_msec >= switch_done_msec


## Skips the rest of the current switch (respawns, tests).
func finish_switch() -> void:
	switch_done_msec = 0


## Rebuilds held items to match the hotbar: drops instances whose slot changed item, creates the
## selected slot's instance if needed, and switches which one is shown.
func refresh() -> void:
	if not initialized:
		return
	for slot in equippables.keys():
		var instance: Equippable = equippables[slot]
		if instance.item == null or inventory.get_slot_item(slot) != instance.item.id:
			remove_equippable(slot)
	var selected := inventory.selected_slot
	if not equippables.has(selected):
		var item := ItemRegistry.get_item(inventory.get_slot_item(selected))
		if item != null and item.is_equippable():
			create_equippable(selected, item)
	set_current(equippables.get(selected) as Equippable)


func create_equippable(slot: int, item: ItemDefinition) -> Equippable:
	var mount := hand_mount if item.mount == ItemDefinition.Mount.HAND else grip_mount
	if mount == null:
		push_error("Player has no mount for %s" % item.id)
		return null
	var instance := item.equip_scene.instantiate() as Equippable
	if instance == null:
		push_error("Equip scene of %s must have an Equippable root" % item.id)
		return null
	instance.name = get_equippable_name(slot, item.id)
	instance.setup(self, item, slot)
	instance.visible = false
	mount.add_child(instance)
	equippables[slot] = instance
	return instance


static func get_equippable_name(slot: int, item_id: String) -> String:
	return "Slot%d_%s" % [slot, item_id]


func remove_equippable(slot: int) -> void:
	var instance: Equippable = equippables.get(slot)
	equippables.erase(slot)
	if instance == null:
		return
	if instance == current:
		instance.is_active = false
		instance.on_unequipped()
		current = null
		equipped_changed.emit(null)
	instance.on_removed()
	# Leave the tree now so a replacement in the same slot gets the same name on every peer.
	instance.get_parent().remove_child(instance)
	instance.queue_free()


func set_current(next: Equippable) -> void:
	if next == current:
		return
	var previous := current
	current = next
	if previous != null:
		previous.is_active = false
		previous.visible = false
		previous.on_unequipped()
	if current != null:
		current.is_active = true
		current.visible = true
		current.on_equipped()
		if previous != null:
			switch_done_msec = Time.get_ticks_msec() + int(switch_seconds * 1000.0)
	equipped_changed.emit(current)


## Owning player, every physics frame with no menu open.
func handle_local_input() -> void:
	var right_down := Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var input := EquipInput.new()
	input.primary_down = Input.is_action_pressed("fire")
	input.primary_pressed = Input.is_action_just_pressed("fire")
	input.secondary_down = right_down
	input.secondary_pressed = right_down and not right_button_was_down
	input.reload_pressed = Input.is_action_just_pressed("reload")
	right_button_was_down = right_down
	if current != null and is_switch_done():
		current.handle_owner_input(input)


# --- Loadout and slot sync ---------------------------------------------------------------------

## Puts every item's starting stack in the hotbar: its starting_slot if free (or already
## holding it), else the first free slot. A stack that's already there is refilled and its item
## state (a gun's rounds) reset. Deterministic, so every peer builds the same hotbar. Items that
## start in the backpack go there instead, on the server only. Returns the hotbar slots filled.
func give_starting_loadout() -> Array[int]:
	var filled: Array[int] = []
	var starting_items: Array[ItemDefinition] = []
	for item in ItemRegistry.get_all():
		if item.starting_count <= 0:
			continue
		if item.starting_in_backpack:
			give_starting_backpack_item(item)
		else:
			starting_items.append(item)
	# Items with a fixed slot first, then the rest in id order.
	starting_items.sort_custom(func(a: ItemDefinition, b: ItemDefinition) -> bool:
		var a_slot := a.starting_slot if a.starting_slot >= 0 else 1000
		var b_slot := b.starting_slot if b.starting_slot >= 0 else 1000
		return a_slot < b_slot if a_slot != b_slot else a.id < b.id
	)
	for item in starting_items:
		var slot := inventory.slots.find(item.id)
		if slot == -1:
			var wanted := item.starting_slot
			slot = wanted if wanted >= 0 and inventory.get_slot_item(wanted).is_empty() else inventory.slots.find("")
		if slot == -1:
			continue
		var saved_state := inventory.get_slot_state(slot)
		inventory.set_slot(slot, item.id, mini(item.starting_count, item.max_stack), saved_state)
		if not saved_state.is_empty():
			inventory.replace_slot_state(slot, {})
		if multiplayer.is_server() and inventory.get_slot_instance_id(slot) == 0:
			inventory.set_slot_instance_id(slot, ItemInstanceIds.allocate())
		filled.append(slot)
	return filled


## Server: refills a starting backpack item (the first one of its kind), or puts it back at its
## starting position if it's gone and the spot is free.
func give_starting_backpack_item(item: ItemDefinition) -> void:
	if backpack == null or not multiplayer.is_server():
		return
	var count := mini(item.starting_count, item.max_stack)
	for existing in backpack.items:
		if existing.item_id == item.id:
			backpack.set_item_count(existing.instance_id, count)
			return
	var placed := SpatialItem.new(ItemInstanceIds.allocate(), item.id, count)
	placed.set_transform_cm(item.starting_backpack_position_cm, 0.0)
	backpack.add_item(placed)


## Matching items carried: hotbar plus backpack.
func count_carried(item_id: String) -> int:
	var total := inventory.count_item(item_id) if inventory != null else 0
	if backpack != null:
		total += backpack.count_item(item_id)
	return total


## Takes up to `amount`, from the backpack first, then the hotbar. Returns how many were taken.
func take_carried(item_id: String, amount: int) -> int:
	var taken := backpack.take_item(item_id, amount) if backpack != null else 0
	if taken < amount and inventory != null:
		taken += inventory.take_item(item_id, amount - taken)
	return taken


## Owner -> server: send me my hotbar (with instance ids) and my backpack.
@rpc("any_peer", "call_remote", "reliable")
func request_owner_sync() -> void:
	if not multiplayer.is_server() or player == null:
		return
	var owner_peer := int(player.get("peer_id"))
	if multiplayer.get_remote_sender_id() != owner_peer:
		return
	inventory.send_all_to(owner_peer)
	if backpack != null:
		backpack.send_full_layout()


## Server: sends hotbar and backpack changes out.
func flush_carried() -> void:
	inventory.flush_sync()
	if backpack != null:
		backpack.flush_sync()


## Server: refill the starting loadout (respawn) and tell the peers.
func reset_loadout() -> void:
	if gets_starting_loadout():
		give_starting_loadout()
	flush_carried()
	refresh()
	finish_switch()


func gets_starting_loadout() -> bool:
	return player == null or not "gets_starting_loadout" in player or bool(player.get("gets_starting_loadout"))


## Server: puts a bought item where it belongs (ammo in the backpack first, everything else in the
## hotbar first) and tells the peers. All or nothing: false, with nothing changed, if it fits
## neither place.
func give_bought(item: ItemDefinition, count: int) -> bool:
	if item == null or count <= 0 or count > item.max_stack:
		return false
	var placed := false
	if item.kind == ItemDefinition.Kind.AMMO:
		placed = add_to_backpack(item, count) or add_to_hotbar(item, count)
	else:
		placed = add_to_hotbar(item, count) or add_to_backpack(item, count)
	if placed:
		flush_carried()
		refresh()
	return placed


## Tops up matching hotbar stacks, then uses empty hotbar slots; only if all of it fits.
func add_to_hotbar(item: ItemDefinition, count: int) -> bool:
	var hotbar_slots := mini(inventory.hotbar_size, inventory.slots.size())
	var room := 0
	for slot in range(hotbar_slots):
		var slot_item := inventory.get_slot_item(slot)
		if slot_item.is_empty():
			room += item.max_stack
		elif item.is_stackable() and slot_item == item.id and inventory.get_slot_state(slot).is_empty():
			room += item.max_stack - inventory.get_slot_count(slot)
	if room < count:
		return false
	var remaining := count
	if item.is_stackable():
		for slot in range(hotbar_slots):
			if remaining <= 0:
				break
			if inventory.get_slot_item(slot) == item.id and inventory.get_slot_state(slot).is_empty():
				var moved := mini(item.max_stack - inventory.get_slot_count(slot), remaining)
				inventory.set_slot_count(slot, inventory.get_slot_count(slot) + moved)
				remaining -= moved
	for slot in range(hotbar_slots):
		if remaining <= 0:
			break
		if inventory.get_slot_item(slot).is_empty():
			var placed := mini(item.max_stack, remaining)
			inventory.set_slot(slot, item.id, placed, {}, ItemInstanceIds.allocate())
			remaining -= placed
	return true


## Tops up a matching backpack stack that can take all of it, else lays a new stack down at the
## lowest free spot (upright or turned a quarter).
func add_to_backpack(item: ItemDefinition, count: int) -> bool:
	if backpack == null:
		return false
	if item.is_stackable():
		for existing in backpack.items:
			if existing.item_id == item.id and existing.state.is_empty() and existing.count + count <= item.max_stack:
				return backpack.set_item_count(existing.instance_id, existing.count + count)
	var placed := SpatialItem.new(ItemInstanceIds.allocate(), item.id, count)
	var step := BACKPACK_SEARCH_STEP_CM
	for angle: float in [0.0, PI / 2.0]:
		var turned := angle > 0.0
		var half := (Vector2(item.size_cm.y, item.size_cm.x) if turned else item.size_cm) / 2.0
		var y := half.y
		while y <= backpack.size_cm.y - half.y + 0.01:
			var x := half.x
			while x <= backpack.size_cm.x - half.x + 0.01:
				placed.set_transform_cm(Vector2(x, y), angle)
				if backpack.add_item(placed):
					return true
				x += step
			y += step
	return false


## Server: empties the hotbar and the backpack (a new match or half time in Team Deathmatch).
func clear_carried() -> void:
	for slot in range(inventory.slots.size()):
		if not inventory.get_slot_item(slot).is_empty():
			inventory.clear_slot(slot)
	if backpack != null:
		backpack.clear()
	flush_carried()
	refresh()


## Server: takes one item from a slot and tells the peers.
func consume_from_slot(slot: int) -> bool:
	if not inventory.consume_from_slot(slot):
		return false
	inventory.flush_sync()
	return true


func _on_slots_changed(_slots: Array[String]) -> void:
	refresh()


func _on_selected_slot_changed(_index: int) -> void:
	refresh()


func _on_slot_state_replaced(slot: int) -> void:
	var instance := get_equippable(slot)
	if instance != null:
		instance.on_state_replaced()
