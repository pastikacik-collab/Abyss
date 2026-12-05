class_name BotDirector
extends Node
## Server-side bot spawning and lifecycle.

const BOT_SCENE := preload("res://scenes/bot/bot.tscn")

@onready var spawner: MultiplayerSpawner = $MultiplayerSpawner

var next_bot_id := 1
var bots: Dictionary[int, CharacterBody3D] = {}


func _ready() -> void:
	spawner.spawn_function = create_bot


func spawn_bot(world_position: Vector3) -> int:
	if not multiplayer.is_server():
		return -1
	var bot_id := next_bot_id
	next_bot_id += 1
	spawner.spawn({"bot_id": bot_id, "position": world_position})
	return bot_id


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
	bot.position = data.position
	bots[int(data.bot_id)] = bot
	return bot
