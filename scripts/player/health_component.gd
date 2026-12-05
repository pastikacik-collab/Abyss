class_name HealthComponent
extends Node
## Server-owned health and a small incapacitated/revive lifecycle.

signal health_changed(current_health: float, maximum_health: float)
signal incapacitated
signal eliminated
signal revived

@export var maximum_health := 100.0
@export var revive_health := 35.0

var current_health := 100.0
var is_incapacitated := false


func _ready() -> void:
	current_health = maximum_health


func apply_damage(amount: float) -> bool:
	if not multiplayer.is_server() or amount <= 0.0:
		return false
	if is_incapacitated:
		var state := get_parent().get_node("State") as PlayerState
		state.status = PlayerState.LifeStatus.ELIMINATED
		eliminated.emit()
		return true
	current_health = maxf(current_health - amount, 0.0)
	health_changed.emit(current_health, maximum_health)
	if current_health <= 0.0:
		is_incapacitated = true
		get_parent().get_node("State").status = PlayerState.LifeStatus.INCAPACITATED
		incapacitated.emit()
	return true


func revive() -> bool:
	if not multiplayer.is_server() or not is_incapacitated:
		return false
	current_health = clampf(revive_health, 1.0, maximum_health)
	is_incapacitated = false
	var state := get_parent().get_node("State") as PlayerState
	state.status = PlayerState.LifeStatus.ALIVE
	health_changed.emit(current_health, maximum_health)
	revived.emit()
	return true


func eliminate() -> bool:
	if not multiplayer.is_server() or not is_incapacitated:
		return false
	var state := get_parent().get_node("State") as PlayerState
	state.status = PlayerState.LifeStatus.ELIMINATED
	eliminated.emit()
	return true
