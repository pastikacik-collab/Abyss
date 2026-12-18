class_name CombatService
extends Node
## Applies authoritative projectile hits to world actors.

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var match_director: MatchDirector = get_node("../MatchDirector")


func apply_projectile_hit(collider: Object, bullet: BulletInstance, damage_scale: float, attacker_peer_id: int = 0) -> bool:
	if not multiplayer.is_server() or collider == null or bullet == null or bullet.definition == null:
		return false
	var hitbox := collider as Node3D
	if hitbox == null:
		return false
	if hitbox is CharacterBody3D and hitbox.has_node("Health") and not hitbox.is_in_group("bots"):
		return false
	var target := hitbox
	var multiplier := 1.0
	if hitbox is Area3D and hitbox.is_in_group("player_hitboxes"):
		multiplier = float(hitbox.get_meta("damage_multiplier", 1.0))
		var ancestor := hitbox.get_parent()
		while ancestor != null:
			if ancestor.get_node_or_null("Health") is HealthComponent:
				target = ancestor as Node3D
				break
			ancestor = ancestor.get_parent()
	elif hitbox.is_in_group("head_hitboxes"):
		target = hitbox.get_parent().get_parent() as Node3D
	var health := target.get_node_or_null("Health") as HealthComponent
	var final_damage := bullet.definition.damage * damage_scale * multiplier
	var damage_applied := false
	if health != null:
		if hitbox.is_in_group("player_hitboxes"):
			var body_part := str(hitbox.get_meta("body_part", ""))
			if body_part.is_empty():
				body_part = hitbox.name.to_lower().replace(" ", "").trim_suffix("hitbox")
			if health.body_part_health.has(body_part):
				damage_applied = health.apply_body_part_damage(body_part, final_damage)
			else:
				damage_applied = health.apply_damage(final_damage)
		else:
			damage_applied = health.apply_damage(final_damage)
	if not damage_applied:
		return false
	if hitbox.is_in_group("player_hitboxes"):
		print("%s hit %s for %.1f damage (x%.2f)" % [hitbox.name, target.name, final_damage, multiplier])
	var target_state := target.get_node_or_null("State") as PlayerState
	if target_state != null and target_state.status == PlayerState.LifeStatus.ELIMINATED:
		if target.is_in_group("bots"):
			get_node("../World/Bots").remove_bot(int(target.get("bot_id")))
		else:
			match_director.eliminate_player(target_state.peer_id)
			players.eliminate_player(target_state.peer_id, attacker_peer_id)
	return true
