class_name ArmorComponent
extends Node
## The armor a player wears: body armor for the torso and a helmet for the head, whatever is in
## those equipment slots. Its class against a bullet's penetration decides how much of a hit it
## stops. What it stops wears down its durability: worn enough it drops a class, and with nothing
## left it stays on but protects no more. The durability is kept in the item's own state, so it stays with the item when it is
## dropped, looted or moved, and the slot's usual sync tells every peer.

signal armor_changed

## Body part -> the equipment slot whose item protects it.
const PART_SLOTS: Dictionary[String, ItemDefinition.EquipSlot] = {
	"head": ItemDefinition.EquipSlot.HELMET,
	"torso": ItemDefinition.EquipSlot.ARMOR,
}

## Item state key; an item without it is undamaged.
const STATE_KEY := "durability"
## Durability this close to 0 counts as destroyed.
const DURABILITY_EPSILON := 0.001
## Penetration it takes to beat one armor class.
const PENETRATION_PER_CLASS := 10.0
## Below this share of its durability, armor counts as one class lower.
const WORN_SHARE := 0.6
## Share of a bullet's damage that always reaches the body, even through armor that stops it.
const BLUNT_SHARE := 0.1

@onready var inventory: ItemContainer = get_node("../Inventory")


func _ready() -> void:
	inventory.slots_changed.connect(_on_slots_changed)


## The inventory slot that protects a body part; -1 for a part that can't be armored.
static func get_slot(part_name: String) -> int:
	if not PART_SLOTS.has(part_name):
		return -1
	return ItemContainer.SLOT_KINDS.find(PART_SLOTS[part_name])


static func get_item_definition(item_id: String) -> ArmorDefinition:
	var item := ItemRegistry.get_item(item_id)
	return item.data as ArmorDefinition if item != null else null


## Share of a bullet's damage (0 to 1) that gets through armor of a class, blunt damage aside.
## Class 4 stops everything up to 30 penetration, half at 35 and nothing from 40 on.
static func get_let_through(penetration: float, armor_class: int) -> float:
	if armor_class <= 0:
		return 1.0
	return clampf(penetration / PENETRATION_PER_CLASS - (armor_class - 1), 0.0, 1.0)


## An armor item's class as worn down as it is; 0 (no protection) once destroyed or for anything else.
static func get_item_class(item_id: String, state: Dictionary) -> int:
	var definition := get_item_definition(item_id)
	var durability := get_item_durability(item_id, state)
	if definition == null or durability <= 0.0:
		return 0
	var is_worn_down := durability < definition.maximum_durability * WORN_SHARE - DURABILITY_EPSILON
	return definition.armor_class - 1 if is_worn_down else definition.armor_class


## What an armor item has when undamaged; 0 for anything else.
static func get_item_maximum_durability(item_id: String) -> float:
	var definition := get_item_definition(item_id)
	return definition.maximum_durability if definition != null else 0.0


static func get_item_durability(item_id: String, state: Dictionary) -> float:
	return float(state.get(STATE_KEY, get_item_maximum_durability(item_id)))


## Whether this is an armor item with nothing left.
static func is_destroyed(item_id: String, state: Dictionary) -> bool:
	return get_item_maximum_durability(item_id) > 0.0 and get_item_durability(item_id, state) <= 0.0


## Whether armor is worn on a body part, destroyed or not.
func is_worn(part_name: String) -> bool:
	return get_maximum_durability(part_name) > 0.0


func get_maximum_durability(part_name: String) -> float:
	var slot := get_slot(part_name)
	return get_item_maximum_durability(inventory.get_slot_item(slot)) if slot >= 0 else 0.0


func get_durability(part_name: String) -> float:
	var slot := get_slot(part_name)
	return get_item_durability(inventory.get_slot_item(slot), inventory.get_slot_state(slot)) if slot >= 0 else 0.0


## The class protecting a body part right now; 0 for none.
func get_armor_class(part_name: String) -> int:
	var slot := get_slot(part_name)
	return get_item_class(inventory.get_slot_item(slot), inventory.get_slot_state(slot)) if slot >= 0 else 0


## Whether the armor on a part stops a bullet completely, letting only blunt damage through: its
## class is high enough and it has the durability for it.
func can_stop_bullet(part_name: String, amount: float, penetration: float) -> bool:
	return (
		get_let_through(penetration, get_armor_class(part_name)) <= 0.0
		and get_durability(part_name) >= amount * (1.0 - BLUNT_SHARE)
	)


## Server: a bullet hits a body part. Stops the share of its damage the armor class allows, wearing
## the armor down by that much; it can't stop more than the durability it has left. Returns the
## damage that reaches the body.
func stop_bullet(part_name: String, amount: float, penetration: float) -> float:
	var let_through := maxf(get_let_through(penetration, get_armor_class(part_name)), BLUNT_SHARE)
	var stoppable := amount * (1.0 - let_through)
	return amount - stoppable + absorb(part_name, stoppable)


## Server: soaks up all damage to a body part, whatever the armor class (blasts, the zone). Returns
## what is left for the body.
func absorb(part_name: String, amount: float) -> float:
	var durability := get_durability(part_name)
	if not multiplayer.is_server() or durability <= 0.0 or amount <= 0.0:
		return amount
	var slot := get_slot(part_name)
	var absorbed := minf(durability, amount)
	var left := durability - absorbed
	inventory.replace_slot_state(slot, {STATE_KEY: left if left > DURABILITY_EPSILON else 0.0})
	inventory.flush_sync()
	return amount - absorbed


func _on_slots_changed(_slots: Array[String]) -> void:
	armor_changed.emit()
