extends "res://tests/test_case.gd"
## The Tunnel map: a player can walk from either team's spawn to every room, nothing leaks out of
## the walls, no spawn point is blocked, and its crates get random loot.

const STEP := 0.25
## The player's capsule, lifted a little off the floor.
const RADIUS := 0.4
const HEIGHT := 1.7
const CENTER_Y := 0.92
const BOUNDS := Rect2(-34.0, -42.0, 68.0, 84.0)

var map: Node3D
var capsule: PhysicsShapeQueryParameters3D


func run_tests() -> Variant:
	map = (load("res://scenes/maps/tunnel.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(map)
	await physics_frame
	await physics_frame
	capsule = PhysicsShapeQueryParameters3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = RADIUS
	shape.height = HEIGHT
	capsule.shape = shape
	test_spawns_are_free()
	test_everything_is_reachable()
	test_teams_do_not_see_each_other()
	test_random_loot()
	map.free()
	return true


func is_free(point: Vector2) -> bool:
	capsule.transform = Transform3D(Basis.IDENTITY, Vector3(point.x, CENTER_Y, point.y))
	return map.get_world_3d().direct_space_state.intersect_shape(capsule, 1).is_empty()


func test_spawns_are_free() -> void:
	for node in map.find_children("*", "Marker3D", true, false):
		var marker := node as Marker3D
		var spot := Vector2(marker.global_position.x, marker.global_position.z)
		expect(is_free(spot), "%s/%s is not blocked" % [marker.get_parent().name, marker.name])


func test_everything_is_reachable() -> void:
	var start := Vector2i(roundi(0.0 / STEP), roundi(-38.0 / STEP))
	var reached: Dictionary[Vector2i, bool] = {start: true}
	var open: Array[Vector2i] = [start]
	var is_sealed := true
	while not open.is_empty() and is_sealed:
		var cell: Vector2i = open.pop_back()
		for direction: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var next := cell + direction
			if reached.has(next) or not is_free(Vector2(next) * STEP):
				continue
			reached[next] = true
			open.append(next)
			is_sealed = is_sealed and BOUNDS.has_point(Vector2(next) * STEP)
	expect(is_sealed, "nobody can walk out of the map")
	var places: Dictionary[String, Vector2] = {
		"blue spawn": Vector2(0.0, 38.0), "hall": Vector2(0.0, 7.5),
		"east room": Vector2(32.0, -1.5), "west room": Vector2(-32.0, 1.5),
		"red junction": Vector2(3.0, -22.0), "blue junction": Vector2(-3.0, 22.0),
		"red mid tunnel": Vector2(-3.5, -30.0), "red hall tunnel": Vector2(3.5, -14.0),
		"east flank": Vector2(20.0, -16.0), "west flank": Vector2(-32.0, -16.0),
		"east link": Vector2(10.0, -19.5), "hall to east room": Vector2(15.0, 4.0),
	}
	for place in places:
		expect(reached.has(Vector2i((places[place] / STEP).round())), "%s can be reached from the red spawn" % place)


func test_teams_do_not_see_each_other() -> void:
	var space := map.get_world_3d().direct_space_state
	for red in (map.get_node("SpawnZones/RedSpawn") as SpawnZone).get_spawn_markers():
		for blue in (map.get_node("SpawnZones/BlueSpawn") as SpawnZone).get_spawn_markers():
			var query := PhysicsRayQueryParameters3D.create(red.global_position, blue.global_position)
			expect(not space.intersect_ray(query).is_empty(), "red %s can't shoot blue %s" % [red.name, blue.name])


func test_random_loot() -> void:
	for entry in RandomLoot.TABLE:
		for item: Array in entry.items:
			expect(ItemRegistry.has_item(str(item[0])), "%s is an item" % item[0])
	var storage := (map.get_node("LootCrates/HallCrateNorth") as LootCrate).storage
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var seen: Dictionary[String, bool] = {}
	for _round in range(200):
		RandomLoot.fill(storage, rng)
		expect(not storage.items.is_empty(), "a crate is never empty")
		expect_eq(storage.validate_layout(storage.items), "", "and its contents fit")
		for item in storage.items:
			seen[item.item_id] = true
	expect(seen.has("rifle_ak74m") and seen.has("rifle_ar15") and seen.has("grenade_frag"), "rifles and grenades turn up")
	storage.clear()
	RandomLoot.refill_crates(self)
	for crate in map.get_node("LootCrates").get_children():
		expect(not (crate as LootCrate).storage.items.is_empty(), "%s is filled for the round" % crate.name)
