class_name ItemDefinition
extends Resource
## Everything the game needs to know about one kind of item. One .tres per item in
## resources/items/; the ItemRegistry finds them by `id`.

enum Kind { MISC, FIREARM, THROWABLE, AMMO }
## Where the held scene attaches on the player.
enum Mount {
	## The rifle grip node (left_hand_bone/Weapon), scaled and rotated for gun models.
	WEAPON_GRIP,
	## The left hand bone itself, for small things like grenades.
	HAND,
}

## Unique id used in hotbars, loot and network messages. Never change it once items exist in play.
@export var id: String = ""
@export var display_name: String = ""
@export var kind: Kind = Kind.MISC
@export var icon: Texture2D
## 1 = one per slot; more = stacks with a count.
@export_range(1, 999) var max_stack: int = 1

@export_group("Equip")
## What the player holds while this item's slot is selected. Its root must extend Equippable.
## Leave empty for items that can't be held.
@export var equip_scene: PackedScene
@export var mount: Mount = Mount.WEAPON_GRIP
## Kind-specific tuning: a WeaponDefinition, GrenadeDefinition, ...
@export var data: Resource

@export_group("Starting loadout")
## How many every player spawns with (0 = none).
@export_range(0, 999) var starting_count: int = 0
## Inventory slot for the starting stack (0-4 = hotbar, 5+ = backpack); -1 = first free slot.
@export_range(-1, 59) var starting_slot: int = -1


func is_stackable() -> bool:
	return max_stack > 1


func is_equippable() -> bool:
	return equip_scene != null
