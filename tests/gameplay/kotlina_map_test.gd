extends "res://tests/test_case.gd"
## The Kotlina map (the round one for battle royale): everything a player should get to can be
## walked to and back from, nobody gets out over the ridge, no spawn point is blocked, and doors
## and stairs let a player's body through.

const STEP := 0.25
## A bit slimmer than the player's capsule, as the steps of the search don't line up with doors.
const SEARCH_RADIUS := 0.3
const PLAYER_RADIUS := 0.4
const PLAYER_HEIGHT := 1.7
## Up or down per STEP: the steepest slope a player walks, 55 degrees.
const MAX_RISE := 0.36
## Where the invisible wall stands.
const EDGE_RADIUS := 57.5

var map: Node3D
var space: PhysicsDirectSpaceState3D
var search_shape: PhysicsShapeQueryParameters3D
## Every place reached from the first spawn: cell -> the floor heights reached there.
var reached: Dictionary[Vector2i, Array] = {}


func run_tests() -> Variant:
	map = (load("res://scenes/maps/kotlina.tscn") as PackedScene).instantiate() as Node3D
	map.get_node("Terrain3D").set("clipmap_target", map)
	root.add_child(map)
	await physics_frame
	await physics_frame
	space = map.get_world_3d().direct_space_state
	search_shape = make_capsule_query(SEARCH_RADIUS)
	test_spawns_are_free()
	explore()
	test_everything_is_reachable()
	test_loot()
	await test_doors_and_stairs()
	map.free()
	return true


func make_capsule_query(radius: float) -> PhysicsShapeQueryParameters3D:
	var query := PhysicsShapeQueryParameters3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = PLAYER_HEIGHT
	query.shape = shape
	return query


## The height of the floor below from, or NAN.
func find_floor(from: Vector3) -> float:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 4.0))
	return (hit.position as Vector3).y if not hit.is_empty() else NAN


func is_free(query: PhysicsShapeQueryParameters3D, feet: Vector3, lift: float) -> bool:
	query.transform = Transform3D(Basis.IDENTITY, feet + Vector3.UP * (PLAYER_HEIGHT * 0.5 + lift))
	return space.intersect_shape(query, 1).is_empty()


func test_spawns_are_free() -> void:
	var query := make_capsule_query(PLAYER_RADIUS)
	var markers := map.find_children("*", "Marker3D", true, false)
	expect(get_nodes_in_group(PlayerRegistry.SPAWN_GROUP).size() >= 6, "six players each have a spawn point")
	for node in markers:
		var marker := node as Marker3D
		var spot := marker.global_position
		var ground := find_floor(spot)
		expect(not is_nan(ground) and spot.y - ground < 1.5, "%s/%s is just above the ground" % [marker.get_parent().name, marker.name])
		expect(is_free(query, Vector3(spot.x, ground, spot.z), 0.15), "%s/%s is not blocked" % [marker.get_parent().name, marker.name])
		# The sandbox zone starts 50 m wide.
		expect(Vector2(spot.x, spot.z).length() < 50.0, "%s/%s is inside the starting zone" % [marker.get_parent().name, marker.name])
	# Players who join a sandbox game appear in a ring around the middle (PlayerRegistry.spawn_player).
	for slot in range(PlayerRegistry.MAX_PLAYERS):
		var angle := TAU * float(slot) / float(PlayerRegistry.MAX_PLAYERS)
		var spot := Vector3(cos(angle) * 3.0, 0.0, sin(angle) * 3.0)
		expect(absf(find_floor(spot + Vector3.UP) - spot.y) < 0.05, "joining place %d is on the floor" % slot)
		expect(is_free(query, spot, 0.1), "joining place %d is not blocked" % slot)


## Walks everywhere from the first spawn point, never up or down more than a player can, so
## whatever is reached can also be left again.
func explore() -> void:
	var spawn := (map.get_node("PlayerSpawns/Spawn1") as Marker3D).global_position
	var start := Vector2i(roundi(spawn.x / STEP), roundi(spawn.z / STEP))
	var height := find_floor(Vector3(start.x * STEP, spawn.y, start.y * STEP))
	reached[start] = [height]
	var open: Array[Vector3] = [Vector3(start.x, height, start.y)]
	while not open.is_empty():
		var at: Vector3 = open.pop_back()
		for direction: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var cell := Vector2i(int(at.x), int(at.z)) + direction
			var feet := Vector3(cell.x * STEP, 0.0, cell.y * STEP)
			feet.y = find_floor(Vector3(feet.x, at.y + 0.9, feet.z))
			if is_nan(feet.y) or absf(feet.y - at.y) > MAX_RISE or was_reached(cell, feet.y, 1.0):
				continue
			if not is_free(search_shape, feet, 0.3):
				continue
			if not reached.has(cell):
				reached[cell] = []
			reached[cell].append(feet.y)
			open.append(Vector3(cell.x, feet.y, cell.y))


func was_reached(cell: Vector2i, height: float, tolerance: float) -> bool:
	for known: float in reached.get(cell, []):
		if absf(known - height) < tolerance:
			return true
	return false


## True when a player can stand within reach metres of point, on the same floor.
func is_near_reached(point: Vector3, reach: float) -> bool:
	var center := Vector2i(roundi(point.x / STEP), roundi(point.z / STEP))
	var cells := ceili(reach / STEP)
	for x in range(-cells, cells + 1):
		for z in range(-cells, cells + 1):
			if Vector2(x, z).length() * STEP <= reach and was_reached(center + Vector2i(x, z), point.y, 0.8):
				return true
	return false


func test_everything_is_reachable() -> void:
	var farthest := 0.0
	for cell in reached:
		farthest = maxf(farthest, Vector2(cell).length() * STEP)
	expect(farthest < EDGE_RADIUS, "nobody gets past the edge (%.1f m)" % farthest)
	expect(farthest > 50.0, "but the whole basin is open")
	for node in map.find_children("*", "Marker3D", true, false):
		var marker := node as Marker3D
		expect(is_near_reached(marker.global_position + Vector3.DOWN * 1.15, 0.5), "%s/%s is connected" % [marker.get_parent().name, marker.name])
	for crate in map.get_node("LootCrates").get_children():
		expect(is_near_reached((crate as Node3D).global_position, 1.4), "%s can be reached" % crate.name)
	for dugout in map.get_node("Trenches").find_children("Dugout*", "Node3D", false, false):
		expect(is_near_reached((dugout as Node3D).global_position, 0.6), "%s can be entered from the trench" % dugout.name)
	expect(is_near_reached(Vector3(0.0, 0.0, -20.0), 0.6), "so can the test extraction point")


func test_loot() -> void:
	RandomLoot.refill_crates(self)
	var crates := map.get_node("LootCrates").get_children()
	expect(crates.size() >= 12, "enough crates for six players")
	for crate in crates:
		expect(not (crate as LootCrate).storage.items.is_empty(), "%s has loot" % crate.name)


## A body shaped and moved like the player's goes through every doorway and up every staircase.
func test_doors_and_stairs() -> void:
	var walkers: Array[Dictionary] = []
	for node in map.get_node("Buildings").find_children("Doorway*", "", true, false):
		var door := node as Node3D
		# The opening is 1 m to the right of the piece's middle.
		walkers.append(add_walker(door, Vector3(1.0, 0.0, 0.9), Vector3(1.0, 0.0, -0.9)))
	for node in map.get_node("Buildings").find_children("Stairs*", "", true, false):
		walkers.append(add_walker(node as Node3D, Vector3(0.0, -0.2, 2.5), Vector3(0.0, 3.0, -2.5)))
	expect(walkers.size() > 15, "there are doors and stairs")
	for _step in range(150):
		await physics_frame
		for walker in walkers:
			var body := walker.body as CharacterBody3D
			var way := (walker.goal as Vector3) - body.global_position
			way.y = 0.0
			var walking := way.normalized() * 4.0 if way.length() > 0.1 else Vector3.ZERO
			body.velocity = Vector3(walking.x, body.velocity.y - 9.8 / 60.0, walking.z)
			body.move_and_slide()
	for walker in walkers:
		var body := walker.body as CharacterBody3D
		var left := body.global_position - (walker.goal as Vector3)
		expect(Vector2(left.x, left.z).length() < 0.3 and absf(left.y) < 0.6, "%s lets a player through (%.2v left)" % [walker.name, left])
		body.free()


func add_walker(piece: Node3D, from: Vector3, to: Vector3) -> Dictionary:
	var body := CharacterBody3D.new()
	body.collision_layer = 0
	body.floor_max_angle = deg_to_rad(55.0)
	body.floor_snap_length = 0.3
	var shape := CollisionShape3D.new()
	shape.shape = CapsuleShape3D.new()
	(shape.shape as CapsuleShape3D).radius = PLAYER_RADIUS
	(shape.shape as CapsuleShape3D).height = PLAYER_HEIGHT
	shape.position.y = PLAYER_HEIGHT * 0.5
	body.add_child(shape)
	map.add_child(body)
	body.global_position = piece.to_global(from) + Vector3.UP * 0.2
	return {"body": body, "goal": piece.to_global(to), "name": "%s/%s" % [piece.get_parent().name, piece.name]}
