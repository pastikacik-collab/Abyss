class_name EquipmentController
extends Node
## Turns the player's hotbar into held items. For each slot whose item has an equip_scene it keeps
## one Equippable instance (named by slot and item, so every peer gets the same node path for its
## RPCs), shows the selected one, and routes the owning player's input to it. Also owns the
## starting loadout and server -> peer hotbar slot sync.

signal equipped_changed(equippable: Equippable)

## Mount for gun models (rotated/scaled to the hand's grip).
@export var grip_mount_path: NodePath = ^"../Torso/Armature/Skeleton3D/left_hand_bone/Weapon"
## Mount for small items held directly in the hand.
@export var hand_mount_path: NodePath = ^"../Torso/Armature/Skeleton3D/left_hand_bone"

var player: CharacterBody3D
var hotbar: HotbarComponent
var grip_mount: Node3D
var hand_mount: Node3D
## Slot index -> live instance for that slot's item.
var equippables: Dictionary[int, Equippable] = {}
var current: Equippable
var right_button_was_down: bool = false
var initialized: bool = false


## Called by the player once its nodes are ready.
func initialize() -> void:
	if initialized:
		return
	initialized = true
	player = get_parent() as CharacterBody3D
	hotbar = player.get_node("Hotbar") as HotbarComponent
	grip_mount = get_node_or_null(grip_mount_path) as Node3D
	hand_mount = get_node_or_null(hand_mount_path) as Node3D
	give_starting_loadout()
	hotbar.slots_changed.connect(_on_slots_changed)
	hotbar.selected_slot_changed.connect(_on_selected_slot_changed)
	refresh()


func get_current() -> Equippable:
	return current


func get_equippable(slot: int) -> Equippable:
	return equippables.get(slot) as Equippable


func get_equipped_weapon() -> Weapon:
	return current as Weapon


func current_supports_ads() -> bool:
	return current != null and current.supports_ads()


## Rebuilds held items to match the hotbar: drops instances whose slot changed item, creates the
## selected slot's instance if needed, and switches which one is shown.
func refresh() -> void:
	if not initialized:
		return
	for slot in equippables.keys():
		var instance: Equippable = equippables[slot]
		if instance.item == null or hotbar.get_slot_item(slot) != instance.item.id:
			remove_equippable(slot)
	var selected := hotbar.selected_slot
	if not equippables.has(selected):
		var item := ItemRegistry.get_item(hotbar.get_slot_item(selected))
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
	if current != null:
		current.handle_owner_input(input)


# --- Loadout and slot sync ---------------------------------------------------------------------

## Puts every item's starting stack in the hotbar: its starting_slot if free (or already holding
## it), else the first free slot. Deterministic, so every peer builds the same hotbar. Returns the
## slots filled.
func give_starting_loadout() -> Array[int]:
	var filled: Array[int] = []
	var starting_items: Array[ItemDefinition] = []
	for item in ItemRegistry.get_all():
		if item.starting_count > 0:
			starting_items.append(item)
	# Items with a fixed slot first, then the rest in id order.
	starting_items.sort_custom(func(a: ItemDefinition, b: ItemDefinition) -> bool:
		var a_slot := a.starting_slot if a.starting_slot >= 0 else 1000
		var b_slot := b.starting_slot if b.starting_slot >= 0 else 1000
		return a_slot < b_slot if a_slot != b_slot else a.id < b.id
	)
	for item in starting_items:
		var slot := hotbar.slots.find(item.id)
		if slot == -1:
			var wanted := item.starting_slot
			slot = wanted if wanted >= 0 and hotbar.get_slot_item(wanted).is_empty() else hotbar.slots.find("")
		if slot == -1:
			continue
		hotbar.set_slot(slot, item.id, mini(item.starting_count, item.max_stack))
		filled.append(slot)
	return filled


## Server: refill the starting loadout (respawn) and tell every peer.
func reset_loadout() -> void:
	var filled := give_starting_loadout()
	for slot in filled:
		broadcast_slot(slot)
	refresh()


## Server: takes one item from a slot and tells every peer.
func consume_from_slot(slot: int) -> bool:
	if not hotbar.consume_from_slot(slot):
		return false
	broadcast_slot(slot)
	return true


func broadcast_slot(slot: int) -> void:
	if multiplayer.is_server() and multiplayer.has_multiplayer_peer():
		sync_slot.rpc(slot, hotbar.get_slot_item(slot), hotbar.get_slot_count(slot))


@rpc("authority", "call_remote", "reliable")
func sync_slot(slot: int, item_id: String, count: int) -> void:
	if item_id.is_empty() or count <= 0:
		hotbar.clear_slot(slot)
	else:
		hotbar.set_slot(slot, item_id, count)


func _on_slots_changed(_slots: Array[String]) -> void:
	refresh()


func _on_selected_slot_changed(_index: int) -> void:
	refresh()
