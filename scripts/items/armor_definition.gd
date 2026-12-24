class_name ArmorDefinition
extends Resource
## What a piece of armor (body armor, helmet) stops, and how much of it before it is destroyed.

## Armor class when undamaged. Class N starts letting bullets through above (N - 1) * 10 penetration
## and stops nothing from N * 10 on.
@export_range(1, 6) var armor_class: int = 3
## Damage it can stop before it is destroyed.
@export_range(1.0, 500.0, 1.0) var maximum_durability: float = 50.0
