class_name BotDirector
extends Node
## Server-side bot spawning and lifecycle.

const BOT_SCENE := preload("res://scenes/bot/bot.tscn")
const CHARACTER_SCENE := preload("res://scenes/characters/character.tscn")
const BOT_COLOR := Color(0.95, 0.95, 0.95)
const MAX_BOTS := 5
const NOTEBOOK_BOTS_PER_USE := 1
const BOT_SPAWN_SPACING := 1.25
## The ground is looked for from this far above a spawn point (the terrain may have been raised
## over it) to this far below.
const GROUND_PROBE_UP := 2.5
const GROUND_PROBE_DOWN := 10.0
## Bots start this far above the ground, so the capsule doesn't cut into a slope.
const GROUND_CLEARANCE := 0.1

@onready var spawner: MultiplayerSpawner = $MultiplayerSpawner

var next_bot_id := 1
var bots: Dictionary[int, CharacterBody3D] = {}


func _ready() -> void:
	spawner.spawn_function = create_bot


func spawn_bot(world_position: Vector3) -> int:
	if not multiplayer.is_server() or bots.size() >= MAX_BOTS:
		return -1
	return _spawn_bot_at(_find_open_spawn_position(world_position), false)


func spawn_notebook_bots(world_position: Vector3) -> int:
	if not multiplayer.is_server():
		return 0
	var spawned := 0
	var requested := mini(NOTEBOOK_BOTS_PER_USE, MAX_BOTS - bots.size())
	for _index in range(maxi(requested, 0)):
		if _spawn_bot_at(_find_open_spawn_position(world_position), false) >= 0:
			spawned += 1
	return spawned


func _spawn_bot_at(world_position: Vector3, is_practice_bot: bool) -> int:
	if bots.size() >= MAX_BOTS or not are_bots_allowed():
		return -1
	var bot_id := next_bot_id
	next_bot_id += 1
	spawner.spawn({"bot_id": bot_id, "position": world_position, "practice_mode": is_practice_bot})
	return bot_id


## Team modes have no bots: a bot belongs to neither team and would kill both.
func are_bots_allowed() -> bool:
	var match_director := get_node_or_null("../../MatchDirector") as MatchDirector
	return match_director == null or match_director.mode == null or match_director.allows_bots()


func spawn_practice_bot(world_position: Vector3) -> int:
	if not multiplayer.is_server() or bots.size() >= MAX_BOTS:
		return -1
	return _spawn_bot_at(_find_open_spawn_position(world_position), true)


func remove_bot(bot_id: int) -> void:
	if not multiplayer.is_server():
		return
	var bot: CharacterBody3D = bots.get(bot_id)
	if is_instance_valid(bot):
		bots.erase(bot_id)
		bot.queue_free()


func create_bot(data: Variant) -> Node:
	var bot := BOT_SCENE.instantiate() as CharacterBody3D
	bot.name = "Bot_%d" % int(data.bot_id)
	bot.set("bot_id", int(data.bot_id))
	bot.set("practice_mode", bool(data.get("practice_mode", false)))
	bot.position = data.position
	var body := CHARACTER_SCENE.instantiate() as CharacterRig
	body.name = "Body"
	body.paint(BOT_COLOR)
	bot.add_child(body)
	bots[int(data.bot_id)] = bot
	return bot


func _find_open_spawn_position(center: Vector3) -> Vector3:
	for slot in range(MAX_BOTS):
		var angle := TAU * float(slot) / float(MAX_BOTS)
		var candidate := _place_on_ground(center + Vector3(cos(angle), 0.0, sin(angle)) * BOT_SPAWN_SPACING)
		var is_clear := true
		for bot in bots.values():
			if is_instance_valid(bot) and bot.global_position.distance_to(candidate) < BOT_SPAWN_SPACING:
				is_clear = false
				break
		if is_clear:
			return candidate
	return _place_on_ground(center)


## Just above the ground at a point, whether the point is over or under it. The point itself when
## there is no ground within reach. Characters standing there don't count as ground.
func _place_on_ground(world_position: Vector3) -> Vector3:
	var query := PhysicsRayQueryParameters3D.create(
		world_position + Vector3.UP * GROUND_PROBE_UP, world_position + Vector3.DOWN * GROUND_PROBE_DOWN
	)
	var space := get_viewport().find_world_3d().direct_space_state
	var excluded: Array[RID] = []
	var hit := space.intersect_ray(query)
	while not hit.is_empty() and hit.collider is CharacterBody3D:
		excluded.append(hit.rid)
		query.exclude = excluded
		hit = space.intersect_ray(query)
	return (hit.position as Vector3) + Vector3.UP * GROUND_CLEARANCE if not hit.is_empty() else world_position
