class_name WeaponDefinition
extends Resource
## Weapon-owned firing cadence and magazine setup; ballistic stats live on the bullet.

enum FireMode { SEMI_AUTO, AUTOMATIC }

@export_range(1.0, 1200.0, 1.0) var fire_rate_rpm := 600.0
@export var fire_mode: FireMode = FireMode.SEMI_AUTO
@export_range(1, 200) var magazine_capacity := 30
@export_range(0, 20) var starting_reserve_magazines := 2
@export_range(0.0, 20.0, 0.05, "degrees") var vertical_recoil_degrees := 1.2
@export_range(0.0, 20.0, 0.05, "degrees") var horizontal_recoil_degrees := 0.4
@export var bullet: BulletDefinition
