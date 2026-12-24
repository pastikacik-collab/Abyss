class_name RandomLoot
extends RefCounted
## Random contents for the loot crates of a map that ask for it (LootCrate.random_loot).

## What one roll can put in a crate: its weight against the others, and item ids with their counts.
const TABLE: Array[Dictionary] = [
	{"weight": 1.0, "items": [["rifle_ak74m", 1], ["ammo_545", 60]]},
	{"weight": 1.0, "items": [["rifle_ar15", 1], ["ammo_556", 60]]},
	{"weight": 2.0, "items": [["smg_mp5sd", 1], ["ammo_9mm", 60]]},
	{"weight": 3.0, "items": [["grenade_frag", 1]]},
	{"weight": 3.0, "items": [["grenade_smoke", 1]]},
	{"weight": 2.0, "items": [["gauze", 2]]},
	{"weight": 1.0, "items": [["tourniquet", 1]]},
	{"weight": 1.0, "items": [["helmet", 1]]},
	{"weight": 1.0, "items": [["ammo_545", 30]]},
	{"weight": 1.0, "items": [["ammo_556", 30]]},
	{"weight": 1.0, "items": [["ammo_9mm", 30]]},
]
const MIN_ROLLS := 2
const MAX_ROLLS := 3


## Server: new contents for every random crate on the map, in place of what is left in them.
static func refill_crates(tree: SceneTree) -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for node in tree.get_nodes_in_group("loot_crates"):
		var crate := node as LootCrate
		if crate != null and crate.random_loot:
			fill(crate.storage, rng)


static func fill(storage: SpatialContainer, rng: RandomNumberGenerator) -> void:
	var weights := PackedFloat32Array()
	for entry in TABLE:
		weights.append(float(entry.weight))
	var rolled: Array[SpatialItem] = []
	for _roll in range(rng.randi_range(MIN_ROLLS, MAX_ROLLS)):
		var entry: Dictionary = TABLE[rng.rand_weighted(weights)]
		for item: Array in entry.items:
			rolled.append(SpatialItem.new(ItemInstanceIds.allocate(), str(item[0]), int(item[1])))
	# Tallest first, so the rows they are laid out in waste little space.
	rolled.sort_custom(func(a: SpatialItem, b: SpatialItem) -> bool: return a.get_size_cm().y > b.get_size_cm().y)
	storage.clear()
	var corner := Vector2.ZERO
	var row_height := 0.0
	for item in rolled:
		var size := item.get_size_cm()
		if corner.x + size.x > storage.size_cm.x:
			corner = Vector2(0.0, corner.y + row_height)
			row_height = 0.0
		if corner.y + size.y > storage.size_cm.y:
			continue
		item.set_transform_cm(corner + size * 0.5, 0.0)
		if storage.add_item(item):
			corner.x += size.x
			row_height = maxf(row_height, size.y)
