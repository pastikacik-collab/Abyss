extends SceneTree

const PLAYER_CONTROLLER := preload("res://scripts/player/player_controller.gd")


func _initialize() -> void:
	assert(PLAYER_CONTROLLER.can_start_jump(true, true, true))
	assert(not PLAYER_CONTROLLER.can_start_jump(false, true, true))
	assert(not PLAYER_CONTROLLER.can_start_jump(true, false, true))
	assert(not PLAYER_CONTROLLER.can_start_jump(true, true, false))
	print("Player jump rules passed.")
	quit()
