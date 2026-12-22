extends RefCounted
## Builds an isolated GameRoot hierarchy matching production node paths for tests.

var game_root: Node3D
var match_director: Node
var world: Node3D
var players: Node3D
var bots: Node
var projectile_service: Node3D
var combat_service: Node
var loot_service: Node
var extraction_service: Node
var zone_controller: Node
var grenades: Node3D
var explosion_service: Node3D
var interaction_service: Node
var inventory_service: InventoryService
var loot_crates: Node3D

## The loadout every test player spawns with, whatever the item files say, so tuning the game's
## loadout doesn't break tests. item id -> [count, equipment slot] or [count, backpack position cm].
## Items not listed start with nothing.
const TEST_LOADOUT := {
	"rifle_ar15": [1, 0],
	"rifle_ak74m": [1, 1],
	"grenade_frag": [2, Vector2(90.0, 5.0)],
	"grenade_smoke": [2, Vector2(97.0, 5.0)],
	"ammo_556": [60, Vector2(5.0, 2.5)],
	"ammo_545": [60, Vector2(16.0, 2.5)],
	"ammo_9mm": [60, Vector2(27.0, 2.5)],
}


## Overrides the starting fields of the registered items in memory (never saved).
static func apply_test_loadout() -> void:
	for item in ItemRegistry.get_all():
		var entry: Array = TEST_LOADOUT.get(item.id, [0, -1])
		item.starting_count = int(entry[0])
		if entry[1] is Vector2:
			item.starting_in_backpack = true
			item.starting_backpack_position_cm = entry[1]
			item.starting_slot = -1
		else:
			item.starting_in_backpack = false
			item.starting_slot = int(entry[1])


static func create(tree: SceneTree, with_floor: bool = false) -> RefCounted:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).new()
	apply_test_loadout()
	tree.get_multiplayer().multiplayer_peer = OfflineMultiplayerPeer.new()

	fixture.game_root = Node3D.new()
	fixture.game_root.name = "GameRoot"

	fixture.match_director = load("res://scripts/match/match_director.gd").new()
	fixture.match_director.name = "MatchDirector"
	fixture.game_root.add_child(fixture.match_director)

	fixture.world = Node3D.new()
	fixture.world.name = "World"
	fixture.game_root.add_child(fixture.world)

	fixture.players = load("res://scripts/player/player_registry.gd").new()
	fixture.players.name = "Players"
	var player_spawner := MultiplayerSpawner.new()
	player_spawner.name = "MultiplayerSpawner"
	player_spawner.spawn_path = NodePath("..")
	fixture.players.add_child(player_spawner)
	fixture.world.add_child(fixture.players)

	fixture.bots = load("res://scripts/world/bot_director.gd").new()
	fixture.bots.name = "Bots"
	var bot_spawner := MultiplayerSpawner.new()
	bot_spawner.name = "MultiplayerSpawner"
	bot_spawner.spawn_path = NodePath("..")
	fixture.bots.add_child(bot_spawner)
	fixture.world.add_child(fixture.bots)

	var loot_root := Node3D.new()
	loot_root.name = "Loot"
	var loot_spawner := MultiplayerSpawner.new()
	loot_spawner.name = "MultiplayerSpawner"
	loot_spawner.spawn_path = NodePath("..")
	loot_root.add_child(loot_spawner)
	fixture.world.add_child(loot_root)

	fixture.projectile_service = load("res://scripts/weapons/projectile_service.gd").new()
	fixture.projectile_service.name = "ProjectileService"
	fixture.world.add_child(fixture.projectile_service)

	if with_floor:
		var floor_body := StaticBody3D.new()
		floor_body.name = "Floor"
		floor_body.position = Vector3(0.0, -0.1, 0.0)
		var floor_shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(120.0, 0.2, 120.0)
		floor_shape.shape = box
		floor_body.add_child(floor_shape)
		fixture.world.add_child(floor_body)

	fixture.combat_service = load("res://scripts/combat/combat_service.gd").new()
	fixture.combat_service.name = "CombatService"
	# Random bleeds would make other tests flaky; bleeding_test.gd sets its own chances.
	fixture.combat_service.light_bleed_chance = 0.0
	fixture.combat_service.heavy_bleed_chance = 0.0
	fixture.game_root.add_child(fixture.combat_service)

	fixture.loot_service = load("res://scripts/inventory/loot_service.gd").new()
	fixture.loot_service.name = "LootService"
	fixture.game_root.add_child(fixture.loot_service)

	fixture.loot_crates = Node3D.new()
	fixture.loot_crates.name = "LootCrates"
	fixture.world.add_child(fixture.loot_crates)

	fixture.inventory_service = InventoryService.new()
	fixture.inventory_service.name = "InventoryService"
	fixture.game_root.add_child(fixture.inventory_service)

	fixture.extraction_service = load("res://scripts/world/extraction_service.gd").new()
	fixture.extraction_service.name = "ExtractionService"
	fixture.game_root.add_child(fixture.extraction_service)

	fixture.grenades = load("res://scripts/weapons/grenade_director.gd").new()
	fixture.grenades.name = "Grenades"
	var grenade_spawner := MultiplayerSpawner.new()
	grenade_spawner.name = "MultiplayerSpawner"
	grenade_spawner.spawn_path = NodePath("..")
	fixture.grenades.add_child(grenade_spawner)
	fixture.world.add_child(fixture.grenades)

	fixture.explosion_service = load("res://scripts/combat/explosion_service.gd").new()
	fixture.explosion_service.name = "ExplosionService"
	fixture.game_root.add_child(fixture.explosion_service)

	# InteractionService looks up these warehouse props by path.
	var warehouse := Node3D.new()
	warehouse.name = "Warehouse"
	for prop_name in ["keypad", "notebook"]:
		var prop := Node3D.new()
		prop.name = prop_name
		prop.position = Vector3(0.0, -50.0, 0.0)
		warehouse.add_child(prop)
	var bot_spawn := Marker3D.new()
	bot_spawn.name = "PracticeBotSpawn"
	bot_spawn.position = Vector3(10.0, 0.0, 10.0)
	warehouse.add_child(bot_spawn)
	fixture.world.add_child(warehouse)

	fixture.interaction_service = load("res://scripts/world/interaction_service.gd").new()
	fixture.interaction_service.name = "InteractionService"
	fixture.game_root.add_child(fixture.interaction_service)

	fixture.zone_controller = load("res://scripts/world/zone_controller.gd").new()
	fixture.zone_controller.name = "ZoneController"
	fixture.game_root.add_child(fixture.zone_controller)

	tree.root.add_child(fixture.game_root)
	return fixture


func add_crate(crate_name: String, crate_position: Vector3, storage_size_cm: Vector2 = Vector2(60.0, 40.0)) -> LootCrate:
	var crate := LootCrate.new()
	crate.name = crate_name
	crate.position = crate_position
	crate.storage_size_cm = storage_size_cm
	loot_crates.add_child(crate)
	return crate


func add_wall(wall_position: Vector3, size: Vector3, rotation_euler: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var wall := StaticBody3D.new()
	wall.position = wall_position
	wall.rotation = rotation_euler
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	wall.add_child(shape)
	world.add_child(wall)
	return wall


func add_target_dummy(dummy_position: Vector3, with_head_hitbox: bool = false, is_bot: bool = false) -> CharacterBody3D:
	var dummy := CharacterBody3D.new()
	dummy.position = dummy_position
	if is_bot:
		dummy.add_to_group("bots")
	var body_shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.42
	capsule.height = 1.8
	body_shape.shape = capsule
	body_shape.position = Vector3(0.0, 0.9, 0.0)
	dummy.add_child(body_shape)

	var state: Node = (load("res://scripts/player/player_state.gd") as GDScript).new()
	state.name = "State"
	dummy.add_child(state)

	var health: Node = (load("res://scripts/player/health_component.gd") as GDScript).new()
	health.name = "Health"
	dummy.add_child(health)

	if with_head_hitbox:
		var head := Node3D.new()
		head.name = "Head"
		head.position = Vector3(0.0, 1.9, 0.0)
		var hitbox := Area3D.new()
		hitbox.name = "HeadHitbox"
		hitbox.add_to_group("head_hitboxes")
		var head_shape := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = 0.42
		head_shape.shape = sphere
		hitbox.add_child(head_shape)
		head.add_child(hitbox)
		dummy.add_child(head)

	world.add_child(dummy)
	return dummy


func dispose() -> void:
	if is_instance_valid(game_root):
		if game_root.get_parent() != null:
			game_root.get_parent().remove_child(game_root)
		game_root.free()
