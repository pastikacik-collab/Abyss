class_name CombatService
extends Node
## Applies authoritative projectile hits and blast damage to world actors.

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var match_director: MatchDirector = get_node("../MatchDirector")


func apply_projectile_hit(collider: Object, bullet: BulletInstance, damage_scale: float, attacker_peer_id: int = 0) -> bool:
	if bullet == null or bullet.definition == null:
		return false
	return apply_hitbox_damage(collider, bullet.definition.damage * damage_scale, attacker_peer_id)


## Damages whatever a hitbox belongs to. Player body-part hitboxes use their damage multiplier.
func apply_hitbox_damage(collider: Object, base_damage: float, attacker_peer_id: int = 0) -> bool:
	if not multiplayer.is_server() or collider == null:
		return false
	var hitbox := collider as Node3D
	if hitbox == null:
		return false
	if hitbox is CharacterBody3D and hitbox.has_node("Health") and not hitbox.is_in_group("bots"):
		return false
	var target := resolve_hitbox_target(hitbox)
	var health := target.get_node_or_null("Health") as HealthComponent
	if health == null or not can_attacker_damage(target, attacker_peer_id):
		return false
	var multiplier := 1.0
	if hitbox is Area3D and hitbox.is_in_group("player_hitboxes"):
		multiplier = float(hitbox.get_meta("damage_multiplier", 1.0))
	var final_damage := base_damage * multiplier
	var damage_applied := false
	var body_part := get_hitbox_body_part(hitbox)
	if health.body_part_health.has(body_part):
		damage_applied = health.apply_body_part_damage(body_part, final_damage)
	else:
		damage_applied = health.apply_damage(final_damage)
	if not damage_applied:
		return false
	if hitbox.is_in_group("player_hitboxes"):
		print("%s hit %s for %.1f damage (x%.2f)" % [hitbox.name, target.name, final_damage, multiplier])
	finish_hit(target, attacker_peer_id)
	return true


## Drops one player body part to 0 health (a blast). Returns false if nothing changed.
func destroy_hitbox_body_part(hitbox: Node3D, attacker_peer_id: int = 0) -> bool:
	if not multiplayer.is_server() or hitbox == null:
		return false
	var target := resolve_hitbox_target(hitbox)
	var health := target.get_node_or_null("Health") as HealthComponent
	if health == null or not can_attacker_damage(target, attacker_peer_id):
		return false
	var body_part := get_hitbox_body_part(hitbox)
	if not health.body_part_health.has(body_part):
		return false
	var remaining := float(health.body_part_health[body_part])
	if not health.apply_body_part_damage(body_part, remaining):
		return false
	finish_hit(target, attacker_peer_id)
	return true


## Takes a bot (or any actor without body parts) straight to elimination.
func kill_actor(target: Node3D, attacker_peer_id: int = 0) -> bool:
	if not multiplayer.is_server() or target == null:
		return false
	var health := target.get_node_or_null("Health") as HealthComponent
	if health == null or health.is_finished() or not can_attacker_damage(target, attacker_peer_id):
		return false
	var damaged := false
	for _step in range(2):
		if health.is_finished():
			break
		damaged = health.apply_damage(maxf(health.current_health, health.maximum_health)) or damaged
	if damaged:
		finish_hit(target, attacker_peer_id)
	return damaged


## False when the match mode protects this target from this attacker (a teammate with
## friendly fire off). Bots and anything that is not a player can always be damaged.
func can_attacker_damage(target: Node3D, attacker_peer_id: int) -> bool:
	if target.is_in_group("bots"):
		return true
	var target_state := target.get_node_or_null("State") as PlayerState
	if target_state == null:
		return true
	return match_director.can_damage(attacker_peer_id, target_state.peer_id)


## The node owning the Health component for a hitbox (player body, bot, or the hitbox itself).
func resolve_hitbox_target(hitbox: Node3D) -> Node3D:
	if hitbox is Area3D and hitbox.is_in_group("player_hitboxes"):
		var ancestor := hitbox.get_parent()
		while ancestor != null:
			if ancestor.get_node_or_null("Health") is HealthComponent:
				return ancestor as Node3D
			ancestor = ancestor.get_parent()
	elif hitbox.is_in_group("head_hitboxes"):
		return hitbox.get_parent().get_parent() as Node3D
	return hitbox


static func get_hitbox_body_part(hitbox: Node) -> String:
	if not hitbox.is_in_group("player_hitboxes"):
		return ""
	var body_part := str(hitbox.get_meta("body_part", ""))
	if body_part.is_empty():
		body_part = hitbox.name.to_lower().replace(" ", "").trim_suffix("hitbox")
	return body_part


## Runs the kill path once a hit left the target eliminated.
func finish_hit(target: Node3D, attacker_peer_id: int) -> void:
	var target_state := target.get_node_or_null("State") as PlayerState
	if target_state == null or target_state.status != PlayerState.LifeStatus.ELIMINATED:
		return
	if target.is_in_group("bots"):
		get_node("../World/Bots").remove_bot(int(target.get("bot_id")))
	else:
		match_director.eliminate_player(target_state.peer_id)
		players.eliminate_player(target_state.peer_id, attacker_peer_id)
