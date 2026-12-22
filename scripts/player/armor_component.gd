class_name ArmorComponent
extends Node
## The armor a player wears: body armor for the torso and a helmet for the head, whatever is in
## those equipment slots. Each soaks up damage to its body part until it is destroyed; it then stays
## on but protects no more. What it has left is kept in the item's own state, so it stays with the item when it is
## dropped, looted or moved, and the slot's usual sync tells every peer.

signal armor_changed

## Body part -> the equipment slot whose item protects it.
const PART_SLOTS: Dictionary[String, ItemDefinition.EquipSlot] = {
	"head": ItemDefinition.EquipSlot.HELMET,
	"torso": ItemDefinition.EquipSlot.ARMOR,
}

## Item state key; an item without it is undamaged.
const STATE_KEY := "armor"
## Armor this close to 0 counts as destroyed.
const ARMOR_EPSILON := 0.001

@onready var inventory: ItemContainer = get_node("../Inventory")


func _ready() -> void:
	inventory.slots_changed.connect(_on_slots_changed)


## The inventory slot that protects a body part; -1 for a part that can't be armored.
static func get_slot(part_name: String) -> int:
	if not PART_SLOTS.has(part_name):
		return -1
	return ItemContainer.SLOT_KINDS.find(PART_SLOTS[part_name])


## What an armor item has when undamaged; 0 for anything else.
static func get_item_maximum(item_id: String) -> float:
	var item := ItemRegistry.get_item(item_id)
	var definition := item.data as ArmorDefinition if item != null else null
	return definition.maximum_armor if definition != null else 0.0


static func get_item_armor(item_id: String, state: Dictionary) -> float:
	return float(state.get(STATE_KEY, get_item_maximum(item_id)))


## Whether this is an armor item with nothing left.
static func is_destroyed(item_id: String, state: Dictionary) -> bool:
	return get_item_maximum(item_id) > 0.0 and get_item_armor(item_id, state) <= 0.0


## Whether armor is worn on a body part, destroyed or not.
func is_worn(part_name: String) -> bool:
	return get_maximum(part_name) > 0.0


func get_maximum(part_name: String) -> float:
	var slot := get_slot(part_name)
	return get_item_maximum(inventory.get_slot_item(slot)) if slot >= 0 else 0.0


func get_armor(part_name: String) -> float:
	var slot := get_slot(part_name)
	return get_item_armor(inventory.get_slot_item(slot), inventory.get_slot_state(slot)) if slot >= 0 else 0.0


## Server: soaks up damage to a body part. Returns what is left for the body.
func absorb(part_name: String, amount: float) -> float:
	var armor := get_armor(part_name)
	if not multiplayer.is_server() or armor <= 0.0 or amount <= 0.0:
		return amount
	var slot := get_slot(part_name)
	var absorbed := minf(armor, amount)
	var left := armor - absorbed
	inventory.replace_slot_state(slot, {STATE_KEY: left if left > ARMOR_EPSILON else 0.0})
	inventory.flush_sync()
	return amount - absorbed


func _on_slots_changed(_slots: Array[String]) -> void:
	armor_changed.emit()
