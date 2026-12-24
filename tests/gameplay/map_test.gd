extends "res://tests/test_case.gd"
## Maps: the catalog, the map in the match settings and the match state, the admin's map picker,
## both map scenes, and the services finding the warehouse props, crates and player spawn points
## of whatever map is loaded under World/Map.


func run_tests() -> Variant:
	test_catalog()
	test_match_settings()
	test_settings_screen()
	await test_map_scenes()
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
