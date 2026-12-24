class_name HealthComponent
extends Node
## Server-owned health, split over body parts. Total health is the sum of the parts.
## The owner dies when a vital part (head, torso) takes more damage than it has left; a part at
## exactly 0 survives until the next hit. Damage to a destroyed non-vital part is spread evenly
## over the parts that still have health.
## Worn armor (ArmorComponent) stops damage meant for the torso or head first; the rest goes through.

signal health_changed(current_health: float, maximum_health: float)
signal body_part_health_changed(health: Dictionary, maximums: Dictionary)
signal incapacitated
signal eliminated
signal revived

const BODY_PART_NAMES: Array[String] = [
	"head", "torso", "stomach", "left_arm", "right_arm", "left_leg", "right_leg",
]
const VITAL_PART_NAMES: Array[String] = ["head", "torso"]
## Health this close to 0 counts as 0, so uneven splits leave no invisible remainder.
const HEALTH_EPSILON := 0.001

## Off: one plain health pool of maximum_health (bots).
@export var uses_body_parts := true
## Pool size without body parts. With body parts it is replaced by the sum of the part maximums.
@export var maximum_health := 100.0
## Least health the vital parts (or the plain pool) have after a revive.
@export var revive_health := 35.0
@export var head_max_health := 40.0
@export var torso_max_health := 80.0
@export var stomach_max_health := 40.0
## Each arm and each leg.
@export var arm_max_health := 15.0
@export var leg_max_health := 25.0
## Off: lethal damage eliminates at once. On: the player goes down (incapacitated) first and
## can be revived, and the next hit eliminates.
@export var incapacitation_enabled := false

var current_health := 100.0
var is_incapacitated := false
## Empty when uses_body_parts is off.
var body_part_health: Dictionary = {}
var body_part_maximums: Dictionary = {}


func _ready() -> void:
	if uses_body_parts:
		body_part_maximums = {
			"head": head_max_health,
			"torso": torso_max_health,
			"stomach": stomach_max_health,
			"left_arm": arm_max_health,
			"right_arm": arm_max_health,
			"left_leg": leg_max_health,
			"right_leg": leg_max_health,
		}
		body_part_health = body_part_maximums.duplicate()
		maximum_health = sum_parts(body_part_maximums)
	current_health = maximum_health


static func sum_parts(parts: Dictionary) -> float:
	var total := 0.0
	for value: float in parts.values():
		total += value
	return total


## True once the owner is eliminated or extracted: no further damage, death or kill credit.
func is_finished() -> bool:
	var state := get_parent().get_node_or_null("State") as PlayerState
	return state != null and (
		state.status == PlayerState.LifeStatus.ELIMINATED
		or state.status == PlayerState.LifeStatus.EXTRACTED
	)


## Damage that hits no particular part (the zone, bot melee): spread over the parts with health.
func apply_damage(amount: float) -> bool:
	if not can_take_damage(amount):
		return false
	if is_incapacitated:
		set_eliminated()
		return true
	var is_lethal := false
	if uses_body_parts:
		is_lethal = spread_damage(amount)
	else:
		current_health = maxf(current_health - amount, 0.0)
		is_lethal = current_health <= 0.0
	finish_damage(is_lethal)
	return true


## Damage to one part. Armor worn on it stops what a bullet of this penetration can't get through;
## the default ignores armor (a bleed).
func apply_body_part_damage(part_name: String, amount: float, penetration: float = INF) -> bool:
	if not can_take_damage(amount) or not body_part_health.has(part_name):
		return false
	if is_incapacitated:
		set_eliminated()
		return true
	var is_lethal := false
	if part_name in VITAL_PART_NAMES or float(body_part_health[part_name]) > 0.0:
		is_lethal = damage_part(part_name, stop_with_armor(part_name, amount, penetration))
	else:
		is_lethal = spread_damage(amount)
	finish_damage(is_lethal)
	return true


## Empties one part, and its armor, whatever they have left (a blast). Destroying a vital part
## is lethal.
func destroy_body_part(part_name: String) -> bool:
	if not body_part_health.has(part_name) or not can_take_damage(1.0):
		return false
	var is_vital := part_name in VITAL_PART_NAMES
	if not is_vital and float(body_part_health[part_name]) <= 0.0:
		return false
	if is_incapacitated:
		set_eliminated()
		return true
	body_part_health[part_name] = 0.0
	absorb_with_armor(part_name, INF)
	finish_damage(is_vital)
	return true


## Eliminates at once, skipping body parts and the downed state.
func kill() -> bool:
	if not can_take_damage(1.0):
		return false
	set_eliminated()
	return true


func can_take_damage(amount: float) -> bool:
	return multiplayer.is_server() and amount > 0.0 and not is_finished()


## Lets the armor worn on a part soak up damage meant for it. Returns the damage left for the body.
func absorb_with_armor(part_name: String, amount: float) -> float:
	var armor := get_parent().get_node_or_null("Armor") as ArmorComponent
	return armor.absorb(part_name, amount) if armor != null else amount


## Lets the armor worn on a part stop what it can of a bullet. Returns the damage left for the body.
func stop_with_armor(part_name: String, amount: float, penetration: float) -> float:
	var armor := get_parent().get_node_or_null("Armor") as ArmorComponent
	return armor.stop_bullet(part_name, amount, penetration) if armor != null else amount


## Takes the damage off one part. Damage beyond what the part had left is lost, unless the part
## is vital: then it is lethal and this returns true.
func damage_part(part_name: String, amount: float) -> bool:
	var remaining := float(body_part_health[part_name]) - amount
	body_part_health[part_name] = remaining if remaining > HEALTH_EPSILON else 0.0
	return part_name in VITAL_PART_NAMES and remaining < -HEALTH_EPSILON


## Splits damage evenly over the parts that still have health. What a non-vital part cannot
## absorb goes to the others. Returns true when lethal: a vital part got more than it had left,
## or no part has any health.
func spread_damage(amount: float) -> bool:
	var remaining := amount
	while remaining > HEALTH_EPSILON:
		var alive_parts: Array[String] = []
		for part_name in BODY_PART_NAMES:
			if float(body_part_health[part_name]) > 0.0:
				alive_parts.append(part_name)
		if alive_parts.is_empty():
			return true
		var share := remaining / alive_parts.size()
		remaining = 0.0
		var is_lethal := false
		for part_name in alive_parts:
			var part_share := absorb_with_armor(part_name, share)
			var overflow := part_share - float(body_part_health[part_name])
			is_lethal = damage_part(part_name, part_share) or is_lethal
			remaining += maxf(overflow, 0.0)
		if is_lethal:
			return true
	return false


## Publishes the new health and runs the death (or downed) transition.
func finish_damage(is_lethal: bool) -> void:
	publish_health()
	if not is_lethal:
		return
	if not incapacitation_enabled:
		set_eliminated()
		return
	is_incapacitated = true
	(get_parent().get_node("State") as PlayerState).status = PlayerState.LifeStatus.INCAPACITATED
	incapacitated.emit()


func set_eliminated() -> void:
	(get_parent().get_node("State") as PlayerState).status = PlayerState.LifeStatus.ELIMINATED
	eliminated.emit()


## Recomputes the total from the parts and tells listeners and, from the server, the clients.
func publish_health() -> void:
	if uses_body_parts:
		current_health = sum_parts(body_part_health)
		body_part_health_changed.emit(body_part_health.duplicate(), body_part_maximums.duplicate())
		if multiplayer.is_server():
			sync_body_part_health.rpc(body_part_health.duplicate())
	health_changed.emit(current_health, maximum_health)


func reset_health() -> void:
	is_incapacitated = false
	current_health = maximum_health
	body_part_health = body_part_maximums.duplicate()
	publish_health()


@rpc("authority", "call_remote", "reliable")
func sync_body_part_health(health: Dictionary) -> void:
	if multiplayer.is_server():
		return
	for part_name in BODY_PART_NAMES:
		if health.has(part_name):
			body_part_health[part_name] = float(health[part_name])
	publish_health()


func revive() -> bool:
	if not multiplayer.is_server() or not is_incapacitated:
		return false
	is_incapacitated = false
	if uses_body_parts:
		for part_name in VITAL_PART_NAMES:
			var part_maximum := float(body_part_maximums[part_name])
			body_part_health[part_name] = clampf(revive_health, float(body_part_health[part_name]), part_maximum)
	else:
		current_health = clampf(revive_health, 1.0, maximum_health)
	(get_parent().get_node("State") as PlayerState).status = PlayerState.LifeStatus.ALIVE
	publish_health()
	revived.emit()
	return true


func eliminate() -> bool:
	if not multiplayer.is_server() or not is_incapacitated:
		return false
	set_eliminated()
	return true
