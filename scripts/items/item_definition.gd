class_name ItemDefinition
extends Resource
## Everything the game needs to know about one kind of item. One .tres per item in
## resources/items/; the ItemRegistry finds them by `id`.

enum Kind { MISC, FIREARM, THROWABLE, AMMO, MEDICAL, ARMOR }
## Where the held scene attaches on the player.
enum Mount {
	## The gun mount in front of the eye (View/Hands/GripMount), held with both hands.
	WEAPON_GRIP,
	## The small-item mount next to it (HandMount), held in the right hand.
	HAND,
}

## Which equipment slot the item is worn or carried ready in. NONE = backpack only.
enum EquipSlot { NONE, MAIN, PISTOL, ARMOR, HELMET }

## Unique id used in hotbars, loot and network messages. Never change it once items exist in play.
@export var id: String = ""
@export var display_name: String = ""
@export var kind: Kind = Kind.MISC
@export var icon: Texture2D
## 1 = one per slot; more = stacks with a count.
@export_range(1, 999) var max_stack: int = 1
## Width × height in centimetres when it lies in a spatial container (the backpack). Placeholder
## sizes for now.
@export var size_cm: Vector2 = Vector2(10.0, 10.0)

@export_group("Equip")
## Main guns fit both main slots; everything else has one slot of its own.
@export var equip_slot: EquipSlot = EquipSlot.NONE
## What the player holds while this item's slot is selected. Its root must extend Equippable.
## Leave empty for items that can't be held.
@export var equip_scene: PackedScene
@export var mount: Mount = Mount.WEAPON_GRIP
## Kind-specific tuning: a WeaponDefinition, GrenadeDefinition, MedicalDefinition, ArmorDefinition, ...
@export var data: Resource

@export_group("Shop")
## Price on the Team Deathmatch buy screen (0 = not for sale).
@export_range(0, 20000, 50) var price: int = 0
## How many one purchase gives (a box of 30 rounds, one grenade, ...).
@export_range(1, 999) var buy_amount: int = 1
## Most a player can carry and still buy more (0 = no limit but space).
@export_range(0, 999) var buy_limit: int = 0

@export_group("Starting loadout")
## How many every player spawns with (0 = none).
@export_range(0, 999) var starting_count: int = 0
## Equipment slot for the starting item (0-1 main, 2 pistol, 3 armor, 4 helmet); -1 = first free
## slot it fits. Ignored when it starts in the backpack.
@export_range(-1, 4) var starting_slot: int = -1
## Start in the backpack instead of an equipment slot, at this centre (cm, from the bottom-left corner).
@export var starting_in_backpack: bool = false
@export var starting_backpack_position_cm: Vector2 = Vector2.ZERO


func is_stackable() -> bool:
	return max_stack > 1


func is_equippable() -> bool:
	return equip_scene != null
