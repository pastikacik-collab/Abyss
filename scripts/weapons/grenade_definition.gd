class_name GrenadeDefinition
extends Resource
## Shared tuning for one kind of throwable grenade (or a launcher's rocket, which explodes the
## same way). Its item (name, stack size, held scene,
## starting count) is the ItemDefinition in resources/items/ that points at this resource.

enum Kind { FRAG, SMOKE, ROCKET }

## FRAG blasts and throws shrapnel; SMOKE releases a smoke cloud that lingers; ROCKET is fired
## from a launcher and blasts like a frag on impact.
@export var kind: Kind = Kind.FRAG
## The thrown body. Its root must use grenade.gd.
@export var scene: PackedScene

## Seconds from the lever coming off to the explosion. Letting it go before throwing "cooks" it.
@export_range(0.5, 10.0, 0.1) var fuse_time: float = 3.5
## Launch speed along the aim direction for a fully charged throw, in m/s.
@export_range(1.0, 40.0, 0.5) var throw_speed: float = 22.0
## A tap of right click throws at this fraction of throw_speed (a gentle lob).
@export_range(0.05, 1.0, 0.05) var min_throw_fraction: float = 0.2
## Seconds right click must be held for a full-strength throw.
@export_range(0.1, 3.0, 0.05) var full_charge_time: float = 1.0
## Extra upward launch speed so throws arc, in m/s.
@export_range(0.0, 10.0, 0.1) var throw_lift: float = 2.0
## Every body part within this distance (and in line of sight) drops to 0 health.
@export_range(0.1, 10.0, 0.1) var blast_radius: float = 2.5
@export_range(0, 200) var fragment_count: int = 120
@export var fragment_bullet: BulletDefinition
## Minimum seconds between two throws by one player.
@export_range(0.0, 5.0, 0.05) var throw_cooldown: float = 0.75

## Played where it explodes, on top of the explosion effect's own sound. Optional.
@export var explosion_sound: AudioStream

@export_group("Rocket")
## Launch speed along the aim, in m/s. The rocket keeps it (no drag).
@export_range(5.0, 300.0, 1.0) var rocket_speed: float = 70.0
## How much gravity pulls the rocket down: 1 = like a thrown grenade, 0 = dead straight.
@export_range(0.0, 1.0, 0.01) var rocket_gravity_scale: float = 0.15

@export_group("Smoke")
## Seconds the grenade keeps pouring out smoke after it pops.
@export_range(1.0, 120.0, 0.5) var smoke_duration: float = 20.0
## The smoke cloud scene spawned when it pops (see scenes/effects/smoke_cloud.tscn).
@export var smoke_scene: PackedScene
