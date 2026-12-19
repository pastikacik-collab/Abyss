class_name HealthComponent
extends Node
## Server-owned health and a small incapacitated/revive lifecycle.

signal health_changed(current_health: float, maximum_health: float)
signal body_part_health_changed(health: Dictionary, maximums: Dictionary)
signal incapacitated
signal eliminated
signal revived

@export var maximum_health := 100.0
@export var revive_health := 35.0
@export var body_part_max_health := 100.0
## Off: reaching 0 health eliminates at once. On: the player goes down (incapacitated) first and
## can be revived, and the next hit eliminates.
@export var incapacitation_enabled := false

var current_health := 100.0
var is_incapacitated := false
var body_part_health: Dictionary = {}
var body_part_maximums: Dictionary = {}

const BODY_PART_NAMES := ["head", "torso", "stomach", "lower"]


func _ready() -> void:
	current_health = maximum_health
	for part_name in BODY_PART_NAMES:
		body_part_health[part_name] = body_part_max_health
		body_part_maximums[part_name] = body_part_max_health


## True once the owner is eliminated or extracted: no further damage, death or kill credit.
func is_finished() -> bool:
	var state := get_parent().get_node_or_null("State") as PlayerState
	return state != null and (
		state.status == PlayerState.LifeStatus.ELIMINATED
		or state.status == PlayerState.LifeStatus.EXTRACTED
	)


func apply_damage(amount: float) -> bool:
	if not multiplayer.is_server() or amount <= 0.0 or is_finished():
		return false
	if is_incapacitated:
		var state := get_parent().get_node("State") as PlayerState
		state.status = PlayerState.LifeStatus.ELIMINATED
		eliminated.emit()
		return true
	current_health = maxf(current_health - amount, 0.0)
	health_changed.emit(current_health, maximum_health)
	if current_health <= 0.0 and not incapacitation_enabled:
		var state := get_parent().get_node("State") as PlayerState
		state.status = PlayerState.LifeStatus.ELIMINATED
		eliminated.emit()
	elif current_health <= 0.0:
		is_incapacitated = true
		get_parent().get_node("State").status = PlayerState.LifeStatus.INCAPACITATED
		incapacitated.emit()
	return true


func apply_body_part_damage(part_name: String, amount: float) -> bool:
	if not multiplayer.is_server() or amount <= 0.0 or not body_part_health.has(part_name) or is_finished():
		return false
	body_part_health[part_name] = maxf(float(body_part_health[part_name]) - amount, 0.0)
	var health_copy := body_part_health.duplicate()
	var maximums_copy := body_part_maximums.duplicate()
	body_part_health_changed.emit(health_copy, maximums_copy)
	sync_body_part_health.rpc(health_copy)
	return apply_damage(amount)


func reset_body_part_health() -> void:
	for part_name in BODY_PART_NAMES:
		body_part_health[part_name] = float(body_part_maximums[part_name])
	body_part_health_changed.emit(body_part_health.duplicate(), body_part_maximums.duplicate())
	if multiplayer.is_server():
		sync_body_part_health.rpc(body_part_health.duplicate())


@rpc("authority", "call_remote", "reliable")
func sync_body_part_health(health: Dictionary) -> void:
	if multiplayer.is_server():
		return
	for part_name in BODY_PART_NAMES:
		if health.has(part_name):
			body_part_health[part_name] = float(health[part_name])
	body_part_health_changed.emit(body_part_health.duplicate(), body_part_maximums.duplicate())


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
