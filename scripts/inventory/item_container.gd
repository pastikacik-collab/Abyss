class_name ItemContainer
extends Node
## Slot-based item storage. On a player it holds what is equipped: main gun 1, main gun 2, pistol,
## body armor, helmet (SLOT_KINDS). The first `hotbar_size` slots (the guns) are the hotbar: they
## can be selected and held. The backpack is a separate SpatialContainer.
##
## `accepts_item` says what may go in a slot. Everything that places items for a player checks it;
## `set_slot` itself doesn't.
##
## Besides the hotbar slots, a quick slot can be selected: it holds nothing itself, but stands for
## one kind of item (QUICK_ITEMS) drawn from the backpack. So can the knife slot (KNIFE_SLOT), which
## always holds the knife.
##
## The server changes it and calls `flush_sync()` to send the changed slots out: equipment slots to
## every peer, any slots past them to the owner only. The starting loadout is built the same way on
## every peer, so it needs no sync.

signal slots_changed(slots: Array[String])
signal selected_slot_changed(index: int)
## The server replaced a slot's item state (e.g. a respawn refilled a gun). Not emitted when a gun
## saves its own state.
signal slot_state_replaced(index: int)

## What each equipment slot takes, and its name on screen.
const SLOT_KINDS: Array[ItemDefinition.EquipSlot] = [
	ItemDefinition.EquipSlot.MAIN,
	ItemDefinition.EquipSlot.MAIN,
	ItemDefinition.EquipSlot.PISTOL,
	ItemDefinition.EquipSlot.ARMOR,
	ItemDefinition.EquipSlot.HELMET,
]
const SLOT_NAMES: Array[String] = ["Main gun 1", "Main gun 2", "Pistol", "Body armor", "Helmet"]
## The knife every player always has, on the number key right after the hotbar's (4). It is not
## stored in any slot, so it can't be dropped or lost.
const KNIFE_ITEM := "knife_m9"
## Selection index of the knife; past any real slot, before the quick slots.
const KNIFE_SLOT := 99
## Items drawn straight from the backpack, on the number keys after the knife's (5, 6, ...).
const QUICK_ITEMS: Array[String] = ["grenade_frag", "grenade_smoke", "gauze", "tourniquet"]
## Selection index of the first quick slot; far past any real slot.
const QUICK_SLOT_BASE := 100

@export_range(1, 10) var hotbar_size: int = 3
@export_range(1, 60) var slot_count: int = 5

## Item id per slot ("" = empty), its stack size, its per-item state, and the instance id of the
## item in it (0 = none assigned yet, e.g. the starting loadout).
var slots: Array[String] = []
var slot_counts: Array[int] = []
var slot_states: Array[Dictionary] = []
var slot_instance_ids: Array[int] = []
var selected_slot: int = 0
## Server: slots changed since the last flush_sync().
var dirty_slots: Dictionary[int, bool] = {}


func _init() -> void:
	resize_slots()


func _ready() -> void:
	resize_slots()


func resize_slots() -> void:
	slot_count = maxi(slot_count, hotbar_size)
	var previous_size: int = slots.size()
	slots.resize(slot_count)
	slot_counts.resize(slot_count)
	slot_states.resize(slot_count)
	slot_instance_ids.resize(slot_count)
	for index in range(previous_size, slot_count):
		slots[index] = ""
		slot_counts[index] = 0
		slot_states[index] = {}
		slot_instance_ids[index] = 0
	if not is_quick_slot(selected_slot):
		selected_slot = clampi(selected_slot, 0, hotbar_size - 1)


func is_valid_slot(index: int) -> bool:
	return index >= 0 and index < slots.size()


func is_hotbar_slot(index: int) -> bool:
	return index >= 0 and index < mini(hotbar_size, slots.size())


static func is_equipment_slot(index: int) -> bool:
	return index >= 0 and index < SLOT_KINDS.size()


## Whether this kind of item may be equipped in this slot.
static func accepts_item(index: int, item_id: String) -> bool:
	var item := ItemRegistry.get_item(item_id)
	return item != null and is_equipment_slot(index) and item.equip_slot == SLOT_KINDS[index]


## How many number keys select something: the hotbar, the knife, then the quick slots.
static func get_selection_key_count(hotbar_slots: int) -> int:
	return hotbar_slots + 1 + QUICK_ITEMS.size()


## What number key `number` (0 = key 1) selects: a hotbar slot, the knife, or a quick slot.
static func get_selection_for_key(number: int, hotbar_slots: int) -> int:
	if number < hotbar_slots:
		return number
	if number == hotbar_slots:
		return KNIFE_SLOT
	return QUICK_SLOT_BASE + number - hotbar_slots - 1


static func is_knife_slot(index: int) -> bool:
	return index == KNIFE_SLOT


static func is_quick_slot(index: int) -> bool:
	return index >= QUICK_SLOT_BASE and index < QUICK_SLOT_BASE + QUICK_ITEMS.size()


## The item a quick slot draws, or "".
static func get_quick_item(index: int) -> String:
	return QUICK_ITEMS[index - QUICK_SLOT_BASE] if is_quick_slot(index) else ""


## The first empty equipment slot this item fits, or -1.
func find_free_slot_for(item_id: String) -> int:
	for index in range(slots.size()):
		if slots[index].is_empty() and accepts_item(index, item_id):
			return index
	return -1


static func get_max_stack(item_id: String) -> int:
	var item := ItemRegistry.get_item(item_id)
	return item.max_stack if item != null else 1


# --- Slots -------------------------------------------------------------------------------------

## `instance_id` -1 keeps the slot's instance id when it already holds this item, else uses 0.
func set_slot(index: int, item_id: String, count: int = 1, state: Dictionary = {}, instance_id: int = -1) -> bool:
	if not is_valid_slot(index) or item_id.is_empty() or count <= 0:
		return false
	if instance_id < 0:
		instance_id = slot_instance_ids[index] if slots[index] == item_id else 0
	if (
		slots[index] == item_id
		and slot_counts[index] == count
		and slot_states[index] == state
		and slot_instance_ids[index] == instance_id
	):
		return false
	slots[index] = item_id
	slot_counts[index] = count
	slot_states[index] = state.duplicate(true)
	slot_instance_ids[index] = instance_id
	mark_changed(index)
	return true


func clear_slot(index: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	slots[index] = ""
	slot_counts[index] = 0
	slot_states[index] = {}
	slot_instance_ids[index] = 0
	mark_changed(index)
	return true


## Sets a slot's stack size. A count of 0 or less empties the slot.
func set_slot_count(index: int, count: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	if count <= 0:
		return clear_slot(index)
	if slot_counts[index] == count:
		return false
	slot_counts[index] = count
	mark_changed(index)
	return true


## Takes one item from a slot. Returns false when the slot is empty.
func consume_from_slot(index: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	return set_slot_count(index, slot_counts[index] - 1)


func get_slot_item(index: int) -> String:
	return slots[index] if is_valid_slot(index) else ""


func get_slot_count(index: int) -> int:
	return slot_counts[index] if is_valid_slot(index) else 0


func get_slot_state(index: int) -> Dictionary:
	return slot_states[index] if is_valid_slot(index) else {}


func get_slot_instance_id(index: int) -> int:
	return slot_instance_ids[index] if is_valid_slot(index) else 0


## Server: gives the item in a slot its instance id (the starting loadout has none at first).
func set_slot_instance_id(index: int, instance_id: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty() or slot_instance_ids[index] == instance_id:
		return false
	slot_instance_ids[index] = instance_id
	mark_changed(index)
	return true


## The slot holding this instance, or -1.
func find_instance(instance_id: int) -> int:
	if instance_id <= 0:
		return -1
	return slot_instance_ids.find(instance_id)


## Stores an item's own state (a gun saving its rounds). Kept on this peer only: the item that
## owns the state already syncs it its own way. Use `replace_slot_state` to push a new state out.
func set_slot_state(index: int, state: Dictionary) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	slot_states[index] = state.duplicate(true)
	return true


## Server: overwrites an item's state, tells the item (slot_state_replaced) and syncs it.
func replace_slot_state(index: int, state: Dictionary) -> bool:
	if not set_slot_state(index, state):
		return false
	mark_changed(index)
	slot_state_replaced.emit(index)
	return true


func get_slot_stack(index: int) -> ItemStack:
	if not is_valid_slot(index) or slots[index].is_empty():
		return null
	return ItemStack.new(slots[index], slot_counts[index], slot_states[index], slot_instance_ids[index])


## Removes and returns a slot's whole stack (null if empty).
func take_stack(index: int) -> ItemStack:
	var stack := get_slot_stack(index)
	if stack != null:
		clear_slot(index)
	return stack


# --- Items by id -------------------------------------------------------------------------------

## Adds items, topping up existing stacks first (stateless items only), then filling empty slots,
## hotbar first. Returns how many were added; the rest didn't fit.
func add_item(item_id: String, count: int = 1, state: Dictionary = {}) -> int:
	if item_id.is_empty() or count <= 0:
		return 0
	var max_stack := get_max_stack(item_id)
	var remaining := count
	if max_stack > 1 and state.is_empty():
		for index in range(slots.size()):
			if remaining <= 0:
				break
			if slots[index] == item_id and slot_states[index].is_empty() and slot_counts[index] < max_stack:
				var moved := mini(max_stack - slot_counts[index], remaining)
				set_slot_count(index, slot_counts[index] + moved)
				remaining -= moved
	while remaining > 0:
		var index := slots.find("")
		if index == -1:
			break
		var placed := mini(max_stack, remaining)
		set_slot(index, item_id, placed, state)
		remaining -= placed
	return count - remaining


## Equips a whole item, unmerged (count, state and instance id kept), in the first empty slot it
## fits. Returns the slot, or -1 if there is none.
func equip_in_free_slot(stack: ItemStack) -> int:
	if stack == null or stack.is_empty():
		return -1
	var index := find_free_slot_for(stack.item_id)
	if index >= 0:
		set_slot(index, stack.item_id, stack.count, stack.state, stack.instance_id)
	return index


## Adds a whole stack. Returns how many fitted.
func add_stack(stack: ItemStack) -> int:
	if stack == null or stack.is_empty():
		return 0
	return add_item(stack.item_id, stack.count, stack.state)


func count_item(item_id: String) -> int:
	var total := 0
	for index in range(slots.size()):
		if slots[index] == item_id:
			total += slot_counts[index]
	return total


func has_item(item_id: String, amount: int = 1) -> bool:
	return amount > 0 and count_item(item_id) >= amount


## Takes up to `amount`, from the backpack first, then the hotbar (last slots first). Returns how
## many were taken.
func take_item(item_id: String, amount: int) -> int:
	if item_id.is_empty() or amount <= 0:
		return 0
	var taken := 0
	for index in range(slots.size() - 1, -1, -1):
		if taken >= amount:
			break
		if slots[index] != item_id:
			continue
		var moved := mini(slot_counts[index], amount - taken)
		set_slot_count(index, slot_counts[index] - moved)
		taken += moved
	return taken


## Removes exactly `amount` or nothing.
func remove_item(item_id: String, amount: int = 1) -> bool:
	if not has_item(item_id, amount):
		return false
	take_item(item_id, amount)
	return true


# --- Selection ---------------------------------------------------------------------------------

func select_slot(index: int) -> bool:
	if not (is_hotbar_slot(index) or is_knife_slot(index) or is_quick_slot(index)) or index == selected_slot:
		return false
	selected_slot = index
	selected_slot_changed.emit(selected_slot)
	return true


func get_selected_item() -> String:
	return get_slot_item(selected_slot)


func get_selected_count() -> int:
	return get_slot_count(selected_slot)


func get_slots_snapshot() -> Array[String]:
	return slots.duplicate()


func get_hotbar_snapshot() -> Array[String]:
	return slots.slice(0, hotbar_size)


# --- Sync --------------------------------------------------------------------------------------

func mark_changed(index: int) -> void:
	if is_inside_tree() and multiplayer.is_server():
		dirty_slots[index] = true
	slots_changed.emit(get_slots_snapshot())


## Forgets pending changes without sending them (every peer made the same change itself).
func clear_dirty() -> void:
	dirty_slots.clear()


## Server: sends every changed slot. Equipment slots go to every peer (they see what you carry),
## others to the owner only.
func flush_sync() -> void:
	var changed := dirty_slots.keys()
	dirty_slots.clear()
	if not multiplayer.is_server() or not multiplayer.has_multiplayer_peer() or not is_inside_tree():
		return
	var owner_peer := get_owner_peer_id()
	var owner_connected := owner_peer in multiplayer.get_peers()
	for index: int in changed:
		if is_equipment_slot(index):
			sync_slot.rpc(index, slots[index], slot_counts[index], slot_states[index], slot_instance_ids[index])
		elif owner_connected:
			sync_slot.rpc_id(
				owner_peer, index, slots[index], slot_counts[index], slot_states[index], slot_instance_ids[index]
			)


## Server: sends every slot to one peer (the owner catching up after spawning).
func send_all_to(peer_id: int) -> void:
	if not multiplayer.is_server() or not peer_id in multiplayer.get_peers():
		return
	for index in range(slots.size()):
		sync_slot.rpc_id(peer_id, index, slots[index], slot_counts[index], slot_states[index], slot_instance_ids[index])


func get_owner_peer_id() -> int:
	var owner_node := get_parent()
	return int(owner_node.get("peer_id")) if owner_node != null and "peer_id" in owner_node else 0


@rpc("authority", "call_remote", "reliable")
func sync_slot(index: int, item_id: String, count: int, state: Dictionary, instance_id: int = 0) -> void:
	if multiplayer.is_server() or not is_valid_slot(index):
		return
	# Same item, new state: the server's word on it (e.g. a gun refilled on respawn).
	var state_changed := slots[index] == item_id and slot_states[index] != state
	if item_id.is_empty() or count <= 0:
		clear_slot(index)
		return
	set_slot(index, item_id, count, state, instance_id)
	if state_changed:
		slot_state_replaced.emit(index)
