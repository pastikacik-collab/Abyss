extends "res://tests/test_case.gd"
## Maps: the catalog, the map in the match settings and the match state, the admin's map picker,
## both map scenes, and the services finding the warehouse props, crates and player spawn points
## of whatever map is loaded under World/Map.


func run_tests() -> Variant:
	test_catalog()
	test_match_settings()
	test_settings_screen()
	await test_map_scenes()
	await test_zakopy()
	test_game_root_scene()
	await test_services_find_the_loaded_map()
	return true


func test_catalog() -> void:
	expect_eq(MapCatalog.DEFAULT, "zakopy", "Zákopy is the default map")
	expect_eq(MapCatalog.get_display_name("zakopy"), "Zákopy", "its name on screen")
	expect_eq(MapCatalog.get_display_name("mapa2"), "mapa2", "the second map's name")
	expect(MapCatalog.has_map("mapa2"), "mapa2 is a map")
	expect(not MapCatalog.has_map("dust2"), "an unknown id is not")
	expect_eq(MapCatalog.sanitize("dust2"), "zakopy", "an unknown map falls back to the default")
	for entry in MapCatalog.MAPS:
		expect(ResourceLoader.exists(MapCatalog.get_scene_path(str(entry.id))), "%s has a scene" % entry.id)


func test_match_settings() -> void:
	expect_eq(MatchSettings.new().map, "zakopy", "new settings use the default map")
	var settings := MatchSettings.new()
	settings.map = "mapa2"
	expect_eq(settings.to_dict().get("map"), "mapa2", "the map travels in the settings")
	expect_eq(MatchSettings.from_dict(settings.to_dict()).map, "mapa2", "and comes back")
	expect_eq(MatchSettings.from_dict({"map": "nowhere"}).map, "zakopy", "an unknown map from a client is refused")
	expect_eq(MatchSettings.from_dict({"map": 5}).map, "zakopy", "so is a map that isn't a string")
	expect_eq(MatchSettings.from_dict({}).map, "zakopy", "no map means the default")
	expect_eq(MatchSettings.map_from_args(PackedStringArray(["--map=mapa2"]), "zakopy"), "mapa2", "--map= picks the server's map")
	expect_eq(MatchSettings.map_from_args(PackedStringArray(["--map=nowhere"]), "zakopy"), "zakopy", "an unknown --map= keeps the fallback")
	expect_eq(MatchSettings.map_from_args(PackedStringArray(), "mapa2"), "mapa2", "no --map= keeps the fallback")

	var director: MatchDirector = (load("res://scripts/match/match_director.gd") as GDScript).new()
	root.add_child(director)
	director.settings.map = "mapa2"
	expect_eq(director.build_match_state().get("map"), "mapa2", "every peer learns the map from the match state")
	director.queue_free()


func test_settings_screen() -> void:
	var screen := MatchSettingsScreen.new()
	root.add_child(screen)
	expect_eq(screen.map_option.item_count, MapCatalog.MAPS.size(), "the admin can pick any map")
	expect_eq(screen.map_option.get_item_text(0), "Zákopy", "listed by name")
	screen.show_data({"mode": MatchSettings.Mode.TEAM_DEATHMATCH, "map": "mapa2"}, [], MatchSettings.Mode.TEAM_DEATHMATCH)
	expect_eq(screen.get_selected_map(), "mapa2", "the server's map is shown")
	expect_eq(screen.read_settings().get("map"), "mapa2", "and sent back when starting")
	screen.map_option.select(0)
	expect_eq(screen.read_settings().get("map"), "zakopy", "a picked map is sent")
	screen.queue_free()


func test_map_scenes() -> void:
	for entry in MapCatalog.MAPS:
		var map_id := str(entry.id)
		var map := (load(MapCatalog.get_scene_path(map_id)) as PackedScene).instantiate()
		var terrain := map.get_node_or_null("Terrain3D")
		if terrain != null:
			terrain.set("clipmap_target", map)
		root.add_child(map)
		await physics_frame
		await physics_frame
		expect(map.get_node_or_null("WorldEnvironment") is WorldEnvironment, "%s has its sky and light" % map_id)
		if map_id != "tunnel":
			expect(map.get_node_or_null("DirectionalLight3D") is DirectionalLight3D, "%s has a sun" % map_id)
		expect(map.get_node_or_null("LootCrates") != null, "%s has a place for crates" % map_id)
		var spawns := get_nodes_in_group(PlayerRegistry.SPAWN_GROUP)
		expect(spawns.size() >= 4, "%s has player spawn points" % map_id)
		var teams: Array[int] = []
		for node in get_nodes_in_group(SpawnZone.GROUP):
			var zone := node as SpawnZone
			teams.append(int(zone.team))
			expect(zone.find_children("*", "Marker3D", false, false).size() >= 5, "%s: each team spawn has five points" % map_id)
		teams.sort()
		expect_eq(teams, [int(Team.Id.RED), int(Team.Id.BLUE)], "%s has a red and a blue spawn" % map_id)
		if map_id == "mapa2":
			for node in spawns:
				var marker := node as Marker3D
				var query := PhysicsRayQueryParameters3D.create(marker.global_position, marker.global_position + Vector3.DOWN * 5.0)
				var hit: Dictionary = (map as Node3D).get_world_3d().direct_space_state.intersect_ray(query)
				expect(not hit.is_empty(), "mapa2 has ground under %s" % marker.name)
		root.remove_child(map)
		map.free()


## Zákopy: a player's body goes through every door and up every staircase, no spawn point is blocked,
## and both teams can walk through the trenches to each other and to every building.
func test_zakopy() -> void:
	var map := (load("res://scenes/maps/zakopy.tscn") as PackedScene).instantiate() as Node3D
	map.get_node("Terrain3D").set("clipmap_target", map)
	root.add_child(map)
	await physics_frame
	await physics_frame
	for node in map.get_node("SpawnZones").find_children("*", "Marker3D", true, false) + map.get_node("PlayerSpawns").get_children():
		var spot := (node as Marker3D).global_position
		var ground := find_floor(map, spot)
		expect(not is_nan(ground) and spot.y - ground < 1.6, "%s/%s is just above the ground" % [node.get_parent().name, node.name])
		expect(is_body_free(map, Vector3(spot.x, ground, spot.z), 0.4), "%s/%s is not blocked" % [node.get_parent().name, node.name])
	var reached := walk_everywhere(map, (map.get_node("SpawnZones/RedSpawn/Spawn3") as Marker3D).global_position, Rect2(-12.0, -42.0, 92.0, 84.0))
	expect(is_reached(reached, (map.get_node("SpawnZones/BlueSpawn/Spawn3") as Marker3D).global_position + Vector3.DOWN * 1.15), "the teams can walk to each other")
	var dugouts := map.get_node("Trenches").find_children("Dugout*", "Node3D", false, false)
	expect(dugouts.size() >= 4, "the trenches have dugouts")
	for dugout in dugouts:
		expect(is_reached(reached, (dugout as Node3D).global_position), "%s can be walked into" % dugout.name)
	var buildings := map.get_node("Buildings").get_children()
	expect(buildings.size() >= 2, "there are buildings")
	for building in buildings:
		expect(is_reached(reached, (building as Node3D).to_global(Vector3(0.0, 0.05, 0.6))), "%s can be walked into" % building.name)
	await walk_through_openings(map)
	map.free()


## The height of the floor below from, or NAN.
func find_floor(map: Node3D, from: Vector3) -> float:
	var hit := map.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 4.0))
	return (hit.position as Vector3).y if not hit.is_empty() else NAN


func make_body_shape(radius: float) -> CapsuleShape3D:
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = 1.7
	return shape


func is_body_free(map: Node3D, feet: Vector3, radius: float) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = make_body_shape(radius)
	query.transform = Transform3D(Basis.IDENTITY, feet + Vector3.UP * 1.15)
	return map.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


## Every place that can be walked to from start and back: quarter-metre cell -> floor heights there.
## No step is steeper than the 55 degrees a player can walk.
func walk_everywhere(map: Node3D, start: Vector3, bounds: Rect2) -> Dictionary[Vector2i, Array]:
	var first := Vector2i(roundi(start.x * 4.0), roundi(start.z * 4.0))
	var height := find_floor(map, start)
	var reached: Dictionary[Vector2i, Array] = {first: [height]}
	var open: Array[Vector3] = [Vector3(first.x, height, first.y)]
	while not open.is_empty():
		var at: Vector3 = open.pop_back()
		for direction: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var cell := Vector2i(int(at.x), int(at.z)) + direction
			var feet := Vector3(cell.x * 0.25, 0.0, cell.y * 0.25)
			if not bounds.has_point(Vector2(feet.x, feet.z)):
				continue
			feet.y = find_floor(map, Vector3(feet.x, at.y + 0.9, feet.z))
			var known: Array = reached.get(cell, [])
			if is_nan(feet.y) or absf(feet.y - at.y) > 0.36 or known.any(func(y: float) -> bool: return absf(y - feet.y) < 1.0):
				continue
			# Slimmer than a player, as the cells don't line up with the doors.
			if not is_body_free(map, feet, 0.3):
				continue
			known.append(feet.y)
			reached[cell] = known
			open.append(Vector3(cell.x, feet.y, cell.y))
	return reached


func is_reached(reached: Dictionary[Vector2i, Array], point: Vector3) -> bool:
	var center := Vector2i(roundi(point.x * 4.0), roundi(point.z * 4.0))
	for x in range(-3, 4):
		for z in range(-3, 4):
			if (reached.get(center + Vector2i(x, z), []) as Array).any(func(y: float) -> bool: return absf(y - point.y) < 0.6):
				return true
	return false


func walk_through_openings(map: Node3D) -> void:
	var goals: Dictionary[CharacterBody3D, Vector3] = {}
	for node in map.get_node("Buildings").find_children("*", "", true, false):
		var is_door := node.name.begins_with("Doorway")
		if not is_door and not node.name.begins_with("Stairs"):
			continue
		var piece := node as Node3D
		var body := CharacterBody3D.new()
		body.name = "%s%s" % [piece.get_parent().name, piece.name]
		body.collision_layer = 0
		body.floor_max_angle = deg_to_rad(55.0)
		body.floor_snap_length = 0.3
		var collision := CollisionShape3D.new()
		collision.shape = make_body_shape(0.4)
		collision.position.y = 0.85
		body.add_child(collision)
		map.add_child(body)
		# A doorway's opening is 1 m to the right of the piece's middle; stairs climb towards -z.
		body.global_position = piece.to_global(Vector3(1.0, 0.2, 0.9) if is_door else Vector3(0.0, 0.0, 2.5))
		goals[body] = piece.to_global(Vector3(1.0, 0.0, -0.9) if is_door else Vector3(0.0, 3.0, -2.5))
	expect(goals.size() >= 8, "there are doors and stairs")
	for _step in range(150):
		await physics_frame
		for body in goals:
			var way := goals[body] - body.global_position
			way.y = 0.0
			var walking := way.normalized() * 4.0 if way.length() > 0.1 else Vector3.ZERO
			body.velocity = Vector3(walking.x, body.velocity.y - 9.8 / 60.0, walking.z)
			body.move_and_slide()
	for body in goals:
		var left := body.global_position - goals[body]
		expect(Vector2(left.x, left.z).length() < 0.3 and absf(left.y) < 0.6, "%s lets a player through (%.2v left)" % [body.name, left])


func test_game_root_scene() -> void:
	var game_root := (load("res://scenes/game/game_root.tscn") as PackedScene).instantiate()
	expect(game_root.get_node_or_null("World/Map/Zakopy") != null, "the game starts on Zákopy, under World/Map")
	expect(game_root.get_node_or_null("World/Map/Zakopy/Warehouse/keypad") != null, "with its warehouse")
	expect(game_root.get_node_or_null("World/Warehouse") == null, "the map is no longer part of the game scene")
	expect(game_root.get_node_or_null("WorldEnvironment") == null, "nor its environment")
	game_root.free()


func test_services_find_the_loaded_map() -> void:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	await physics_frame
	var world: Node3D = fixture.world
	world.get_node("Warehouse").free()
	world.get_node("LootCrates").free()
	var interaction: InteractionService = fixture.interaction_service
	expect(interaction.keypad == null, "no keypad on a map without a warehouse")
	expect(interaction._classify(world) == null, "and nothing to aim at")

	var holder := Node3D.new()
	holder.name = "Map"
	world.add_child(holder)
	var map := Node3D.new()
	map.name = "SomeMap"
	holder.add_child(map)
	var warehouse := Node3D.new()
	warehouse.name = "Warehouse"
	map.add_child(warehouse)
	var keypad := Node3D.new()
	keypad.name = "keypad"
	warehouse.add_child(keypad)
	var crates := Node3D.new()
	crates.name = "LootCrates"
	map.add_child(crates)
	var crate := LootCrate.new()
	crate.name = "MapCrate"
	crates.add_child(crate)
	var spawn := Marker3D.new()
	spawn.add_to_group(PlayerRegistry.SPAWN_GROUP)
	map.add_child(spawn)

	expect_eq(interaction.keypad, keypad, "the keypad of the loaded map is found")
	expect(interaction.notebook == null, "a prop the map lacks stays null")
	expect_eq((fixture.inventory_service as InventoryService).get_crate("MapCrate"), crate, "crates of the loaded map are found")
	expect((fixture.players as PlayerRegistry).get_spawn_markers().has(spawn), "so are its player spawn points")
	fixture.dispose()
