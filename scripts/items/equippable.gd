class_name Equippable
extends Node3D
## Base for anything a player holds from a hotbar slot (guns, grenades, later melee/tools).
## The EquipmentController instances the item's equip_scene once per slot, keeps it while the
## slot holds that item (so it keeps its state, e.g. ammo), shows the selected one and routes the
## owner's input to it. Subclasses override the hooks below.

## Set by the EquipmentController before the node enters the tree.
var item: ItemDefinition
var slot_index: int = -1
var equipment: EquipmentController
## True while this is the selected, shown item.
var is_active: bool = false


func setup(owner_equipment: EquipmentController, item_definition: ItemDefinition, slot: int) -> void:
	equipment = owner_equipment
	item = item_definition
	slot_index = slot


## The player holding this, or null outside a player (standalone tests).
func get_wielder() -> CharacterBody3D:
	if equipment != null:
		return equipment.player
	var ancestor := get_parent()
	while ancestor != null:
		if ancestor is CharacterBody3D:
			return ancestor as CharacterBody3D
		ancestor = ancestor.get_parent()
	return null


## Kind-specific tuning from the item (WeaponDefinition, GrenadeDefinition, ...).
func get_item_data() -> Resource:
	return item.data if item != null else null


## Called on every peer when this becomes the selected item.
func on_equipped() -> void:
	pass


## Called on every peer when another slot is selected. The node stays alive (hidden).
func on_unequipped() -> void:
	pass


## Called on every peer just before the node is freed (its slot now holds something else).
func on_removed() -> void:
	pass


## Called on every peer when the server replaced this item's saved state in its inventory slot
## (e.g. a respawn refilled a gun). Reload anything read from it.
func on_state_replaced() -> void:
	pass


## Owning player only, every physics frame while equipped and no menu is open.
func handle_owner_input(_input: EquipInput) -> void:
	pass


## Whether right click aims down sights with this item.
func supports_ads() -> bool:
	return false
