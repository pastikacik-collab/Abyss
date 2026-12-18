class_name GrenadeDefinition
extends Resource
## Shared tuning for one kind of throwable grenade.

## Seconds from pulling the pin to the explosion. Holding the grenade "cooks" it.
@export_range(0.5, 10.0, 0.1) var fuse_time: float = 3.5
## Launch speed along the aim direction, in m/s.
@export_range(1.0, 40.0, 0.5) var throw_speed: float = 14.0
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
