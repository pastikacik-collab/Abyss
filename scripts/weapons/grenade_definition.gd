class_name GrenadeDefinition
extends Resource
## Shared tuning for one kind of throwable grenade.

enum Kind { FRAG, SMOKE }

## FRAG blasts and throws shrapnel; SMOKE releases a smoke cloud that lingers.
@export var kind: Kind = Kind.FRAG
## Hotbar item id this grenade is thrown from (see ItemCatalog).
@export var item_id: String = "grenade_frag"
## The thrown body. Its root must use grenade.gd.
@export var scene: PackedScene
## What the player holds in their hand while this grenade is selected.
@export var hand_mesh: Mesh
## Hotbar slot index the starting stack goes into, if free.
@export_range(0, 9) var starting_slot: int = 1

## Seconds from the lever coming off to the explosion. Letting it go before throwing "cooks" it.
@export_range(0.5, 10.0, 0.1) var fuse_time: float = 3.5
## Launch speed along the aim direction for a fully charged throw, in m/s.
@export_range(1.0, 40.0, 0.5) var throw_speed: float = 14.0
## A tap of right click throws at this fraction of throw_speed (a gentle lob).
@export_range(0.05, 1.0, 0.05) var min_throw_fraction: float = 0.3
## Seconds right click must be held for a full-strength throw.
@export_range(0.1, 3.0, 0.05) var full_charge_time: float = 1.0
## Extra upward launch speed so throws arc, in m/s.
@export_range(0.0, 10.0, 0.1) var throw_lift: float = 2.0
## Every body part within this distance (and in line of sight) drops to 0 health.
@export_range(0.1, 10.0, 0.1) var blast_radius: float = 1.0
@export_range(0, 200) var fragment_count: int = 40
@export var fragment_bullet: BulletDefinition
## Grenades each player spawns with.
@export_range(0, 10) var starting_count: int = 2
## Minimum seconds between two throws by one player.
@export_range(0.0, 5.0, 0.05) var throw_cooldown: float = 0.75

@export_group("Smoke")
## Seconds the grenade keeps pouring out smoke after it pops.
@export_range(1.0, 120.0, 0.5) var smoke_duration: float = 20.0
## The smoke cloud scene spawned when it pops (see scenes/effects/smoke_cloud.tscn).
@export var smoke_scene: PackedScene
