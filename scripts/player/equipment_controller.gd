class_name EquipmentController
extends Node
## Turns the hotbar (the equipped guns) and the quick slots (grenades drawn from the backpack) into
## held items. For each slot whose item has an equip_scene it keeps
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
@export var grip_mount_path: NodePath = ^"../View/Hands/GripMount"
## Mount for small items held directly in the hand.
@export var hand_mount_path: NodePath = ^"../View/Hands/HandMount"

var player: CharacterBody3D
var inventory: ItemContainer
## The spatial backpack (null on bodies without one).
var backpack: SpatialContainer
var grip_mount: Node3D
var hand_mount: Node3D
## Slot index -> live instance for that slot's item.
var equippables: Dictionary[int, Equippable] = {}
var current: Equippable
## The gun slot to go back to when a quick slot runs out.
var last_hotbar_slot: int = 0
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
	if backpack != null:
		backpack.layout_changed.connect(_on_backpack_changed)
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


## How much of drawing the item in hand is left, from 1 to 0. Ends when the server would accept its
## first use, so nothing is ever fired from a lowered hand.
func get_draw_left() -> float:
	var total := switch_seconds * 1000.0 - SWITCH_SERVER_GRACE_MSEC
	if total <= 0.0:
		return 0.0
	return clampf((switch_done_msec - SWITCH_SERVER_GRACE_MSEC - Time.get_ticks_msec()) / total, 0.0, 1.0)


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
		if instance.item == null or get_item_in(slot) != instance.item.id:
			remove_equippable(slot)
	var selected := inventory.selected_slot
	if not equippables.has(selected):
		var item := ItemRegistry.get_item(get_item_in(selected))
		if item != null and item.is_equippable():
			create_equippable(selected, item)
	set_current(equippables.get(selected) as Equippable)


## The item a hotbar, knife or quick slot puts in hand.
func get_item_in(slot: int) -> String:
	if ItemContainer.is_knife_slot(slot):
		return ItemContainer.KNIFE_ITEM
	if ItemContainer.is_quick_slot(slot):
		return ItemContainer.get_quick_item(slot)
	return inventory.get_slot_item(slot)


## How many of that item are left. Only the server and the owner know a backpack; other peers trust
## the server not to select an empty quick slot.
func get_count_in(slot: int) -> int:
	if ItemContainer.is_knife_slot(slot):
		return 1
	if not ItemContainer.is_quick_slot(slot):
		return inventory.get_slot_count(slot)
	if not knows_backpack():
		return 1
	return backpack.count_item(ItemContainer.get_quick_item(slot)) if backpack != null else 0


func knows_backpack() -> bool:
	return multiplayer.is_server() or int(player.get("peer_id")) == multiplayer.get_unique_id()


## A gun slot can always be selected (empty = bare hands), a quick slot only with something to draw.
func can_select(slot: int) -> bool:
	return not ItemContainer.is_quick_slot(slot) or get_count_in(slot) > 0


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

## Equips every starting item: in its starting_slot if free, else the first free slot it fits. An
## item the player still has is refilled where it is and its state (a gun's rounds) reset.
## Deterministic, so every peer builds the same slots. Items that start in the backpack go there
## instead, on the server only. Returns the slots filled.
func give_starting_loadout() -> Array[int]:
	var filled: Array[int] = []
	var starting_items: Array[ItemDefinition] = []
	for item in ItemRegistry.get_all():
		if item.starting_count <= 0:
			continue
		if item.starting_in_backpack and not inventory.slots.has(item.id):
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
		if slot == -1 and refill_in_backpack(item):
			continue
		if slot == -1:
			var wanted := item.starting_slot
			if (
				ItemContainer.accepts_item(wanted, item.id)
				and inventory.is_valid_slot(wanted)
				and inventory.get_slot_item(wanted).is_empty()
			):
				slot = wanted
			else:
				slot = inventory.find_free_slot_for(item.id)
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
	if backpack == null or not multiplayer.is_server() or refill_in_backpack(item):
		return
	var placed := SpatialItem.new(ItemInstanceIds.allocate(), item.id, mini(item.starting_count, item.max_stack))
	placed.set_transform_cm(item.starting_backpack_position_cm, 0.0)
	backpack.add_item(placed)


## Server: resets the first backpack item of this kind to its starting count and a fresh state.
## False if the backpack has none.
func refill_in_backpack(item: ItemDefinition) -> bool:
	if backpack == null or not multiplayer.is_server():
		return false
	for existing in backpack.items:
		if existing.item_id == item.id:
			var had_state := not existing.state.is_empty()
			existing.state = {}
			if not backpack.set_item_count(existing.instance_id, mini(item.starting_count, item.max_stack)) and had_state:
				backpack.mark_changed()
			return true
	return false


## Matching items carried: equipped plus backpack.
func count_carried(item_id: String) -> int:
	var total := inventory.count_item(item_id) if inventory != null else 0
	if backpack != null:
		total += backpack.count_item(item_id)
	return total


## Items carried that count towards the buy limit: destroyed armor doesn't.
func count_towards_limit(item_id: String) -> int:
	var total := count_carried(item_id)
	for slot in range(inventory.slots.size() if inventory != null else 0):
		if inventory.get_slot_item(slot) == item_id and ArmorComponent.is_destroyed(item_id, inventory.get_slot_state(slot)):
			total -= 1
	if backpack != null:
		for existing in backpack.items:
			if existing.item_id == item_id and ArmorComponent.is_destroyed(item_id, existing.state):
				total -= 1
	return total


## The equipment slot a bought item goes in: a free one, else one holding destroyed armor, which it
## replaces. -1 if there is none.
func find_slot_for_bought(item_id: String) -> int:
	var free_slot := inventory.find_free_slot_for(item_id)
	if free_slot >= 0:
		return free_slot
	for slot in range(inventory.slots.size()):
		if (
			ItemContainer.accepts_item(slot, item_id)
			and ArmorComponent.is_destroyed(inventory.get_slot_item(slot), inventory.get_slot_state(slot))
		):
			return slot
	return -1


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


## Server: equips a bought item if a slot it fits is free or holds destroyed armor, else puts it in the backpack, and tells
## the peers. All or nothing: false, with nothing changed, if there's no room.
## to_hand: a gun goes in its hotbar slot and in hand (see give_bought_to_hand); everything else,
## and a gun that can't, is placed as usual.
func give_bought(item: ItemDefinition, count: int, to_hand: bool = false) -> bool:
	if item == null or count <= 0 or count > item.max_stack:
		return false
	if to_hand and give_bought_to_hand(item, count):
		return true
	var slot := find_slot_for_bought(item.id)
	var placed := (
		inventory.set_slot(slot, item.id, count, {}, ItemInstanceIds.allocate()) if slot >= 0
		else add_to_backpack(item, count)
	)
	if placed:
		flush_carried()
		refresh()
	return placed


## Server: puts a bought gun in a hotbar slot it fits and selects it, telling the owner. A free slot
## first; else it takes the place of the gun in hand if that one fits the same kind of slot, else
## of the first such gun, which goes to the backpack. False, with nothing changed, for items with
## no hotbar slot or when the old gun doesn't fit in the backpack.
func give_bought_to_hand(item: ItemDefinition, count: int) -> bool:
	var slot := find_hand_slot_for(item.id)
	if slot < 0:
		return false
	if not inventory.get_slot_item(slot).is_empty():
		var old := inventory.take_stack(slot)
		if not lay_in_backpack(old):
			inventory.set_slot(slot, old.item_id, old.count, old.state, old.instance_id)
			return false
	inventory.set_slot(slot, item.id, count, {}, ItemInstanceIds.allocate())
	flush_carried()
	inventory.select_slot(slot)
	refresh()
	var owner_peer := int(player.get("peer_id")) if player != null else 0
	if multiplayer.is_server() and owner_peer in multiplayer.get_peers():
		player.rpc_id(owner_peer, &"correct_hotbar_slot", slot)
	return true


## The hotbar slot a bought gun goes in: a free one it fits, else the one in hand if it fits the
## gun, else the first one that does. -1 for an item no hotbar slot takes.
func find_hand_slot_for(item_id: String) -> int:
	var fitting: Array[int] = []
	for slot in range(inventory.slots.size()):
		if inventory.is_hotbar_slot(slot) and ItemContainer.accepts_item(slot, item_id):
			if inventory.get_slot_item(slot).is_empty():
				return slot
			fitting.append(slot)
	if fitting.is_empty():
		return -1
	return inventory.selected_slot if fitting.has(inventory.selected_slot) else fitting[0]


## Server: takes in a whole item (picked up from the ground), keeping its count, state and instance
## id: into the first empty equipment slot it fits, else the backpack. False if neither has room.
func take_in(stack: ItemStack) -> bool:
	if stack == null or stack.is_empty():
		return false
	if inventory.equip_in_free_slot(stack) == -1 and not lay_in_backpack(stack):
		return false
	flush_carried()
	return true


## Tops up a matching backpack stack that can take all of it, else lays a new stack down.
func add_to_backpack(item: ItemDefinition, count: int) -> bool:
	if backpack == null:
		return false
	if item.is_stackable():
		for existing in backpack.items:
			if existing.item_id == item.id and existing.state.is_empty() and existing.count + count <= item.max_stack:
				return backpack.set_item_count(existing.instance_id, existing.count + count)
	return lay_in_backpack(ItemStack.new(item.id, count, {}, ItemInstanceIds.allocate()))


## Lays an item in the backpack at the lowest free spot (upright or turned a quarter).
func lay_in_backpack(stack: ItemStack) -> bool:
	if backpack == null:
		return false
	var placed := SpatialItem.new(stack.instance_id, stack.item_id, stack.count, stack.state)
	var size_cm := SpatialItem.size_of(stack.item_id)
	var step := BACKPACK_SEARCH_STEP_CM
	for angle: float in [0.0, PI / 2.0]:
		var half := (Vector2(size_cm.y, size_cm.x) if angle > 0.0 else size_cm) / 2.0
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


## Server: empties the equipment slots and the backpack (a new match or half time in Team Deathmatch).
func clear_carried() -> void:
	for slot in range(inventory.slots.size()):
		if not inventory.get_slot_item(slot).is_empty():
			inventory.clear_slot(slot)
	if backpack != null:
		backpack.clear()
	flush_carried()
	refresh()


## Server: takes one item from a slot (from the backpack for a quick slot) and tells the peers.
func consume_from_slot(slot: int) -> bool:
	if ItemContainer.is_quick_slot(slot):
		if backpack == null or backpack.take_item(ItemContainer.get_quick_item(slot), 1) == 0:
			return false
		backpack.flush_sync()
		return true
	if not inventory.consume_from_slot(slot):
		return false
	inventory.flush_sync()
	return true


func _on_slots_changed(_slots: Array[String]) -> void:
	refresh()


func _on_selected_slot_changed(index: int) -> void:
	if inventory.is_hotbar_slot(index):
		last_hotbar_slot = index
	refresh()


## Server and owner: the last grenade is gone, so the gun comes back out.
func _on_backpack_changed() -> void:
	if knows_backpack() and not can_select(inventory.selected_slot):
		inventory.select_slot(last_hotbar_slot)


func _on_slot_state_replaced(slot: int) -> void:
	var instance := get_equippable(slot)
	if instance != null:
		instance.on_state_replaced()
