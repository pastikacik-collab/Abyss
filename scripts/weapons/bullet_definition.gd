class_name BulletDefinition
extends Resource
## Shared ballistic properties for one kind of cartridge.

@export_range(0.1, 1000.0, 0.1) var damage := 25.0
@export_range(0.1, 5000.0, 0.1) var muzzle_velocity := 0.2
@export_range(1.0, 2000.0, 1.0) var maximum_range := 100.0
@export_range(0.0, 4.0, 0.05) var gravity_scale := 0.0
@export_range(0.0, 1.0, 0.01) var ricochet_chance := 0.0
@export_range(0, 5) var maximum_ricochets := 0
@export_range(0.1, 1.0, 0.01) var ricochet_speed_retention := 0.7
@export_range(0.1, 1.0, 0.01) var ricochet_damage_retention := 0.65
## Share of its damage a bullet keeps after going through a player (or bot) it hit, for the next
## one behind. Armored: the part it hit had armor left (body armor on the torso, a helmet on the
## head). 0 stops the bullet in the first body it hits.
@export_range(0.0, 1.0, 0.01) var penetration_retention_armored := 0.0
@export_range(0.0, 1.0, 0.01) var penetration_retention_unarmored := 0.0
