class_name BotDirector
extends Node
## Server-side bot spawning and lifecycle.

const BOT_SCENE := preload("res://scenes/bot/bot.tscn")
const BOT_BODY_SCENE := preload("res://scenes/bot/bot_body.tscn")
const MAX_BOTS := 5
const NOTEBOOK_BOTS_PER_USE := 1
const BOT_SPAWN_SPACING := 1.25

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
	var bot_body := BOT_BODY_SCENE.instantiate() as Node3D
	var player_body := bot_body.get_node("PlayerBody") as CharacterBody3D
	player_body.set_script(null)
	player_body.collision_layer = 0
	player_body.collision_mask = 0
	for camera_node in player_body.find_children("*", "Camera3D", true, false):
		var camera := camera_node as Camera3D
		camera.current = false
	for path in ["CollisionShape3D", "State", "Health", "Footsteps"]:
		var child := player_body.get_node_or_null(path)
		if child != null:
			player_body.remove_child(child)
			child.free()
	var animation_tree := player_body.get_node("Torso/AnimationTree") as AnimationTree
	animation_tree.active = true
	animation_tree.set("parameters/BlendAimPitch/blend_position", 0.0)
	bot.add_child(bot_body)
	bots[int(data.bot_id)] = bot
	return bot


func _find_open_spawn_position(center: Vector3) -> Vector3:
	for slot in range(MAX_BOTS):
		var angle := TAU * float(slot) / float(MAX_BOTS)
		var candidate := center + Vector3(cos(angle), 0.0, sin(angle)) * BOT_SPAWN_SPACING
		var is_clear := true
		for bot in bots.values():
			if is_instance_valid(bot) and bot.global_position.distance_to(candidate) < BOT_SPAWN_SPACING:
				is_clear = false
				break
		if is_clear:
			return candidate
	return center
