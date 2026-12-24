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
## How well the bullet goes through armor and bodies. Every 10 beats one armor class (see
## ArmorComponent.get_let_through); a body takes 20. What it uses up going through costs it speed
## and damage in the same proportion.
@export_range(0.0, 60.0, 1.0) var penetration := 0.0
