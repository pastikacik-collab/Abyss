class_name CombatService
extends Node
## Applies authoritative projectile hits and blast damage to world actors.

## Chance per hit on a body part to open a bleed there. Later these come from the bullet type.
@export_range(0.0, 1.0, 0.01) var light_bleed_chance: float = 0.25
@export_range(0.0, 1.0, 0.01) var heavy_bleed_chance: float = 0.1

## A body stops bullets from flying on like armor of this class, but takes their full damage.
const BODY_CLASS := 2

## Meta on an actor: the source of the last hit that hurt it (a weapon's item id such as
## "pistol_makarov", or "grenade" or "launcher" for a blast). A kill pays by it, bleeding to death
## included.
const LAST_HIT_META := &"last_hit_source"

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var match_director: MatchDirector = get_node("../MatchDirector")


## `penetration` is what the bullet has left; negative means all its definition gives it.
func apply_projectile_hit(
	collider: Object,
	bullet: BulletInstance,
	damage_scale: float,
	attacker_peer_id: int = 0,
	penetration: float = -1.0,
	source: String = ""
) -> bool:
	if bullet == null or bullet.definition == null:
		return false
	var penetration_left := penetration if penetration >= 0.0 else bullet.definition.penetration
	return apply_hitbox_damage(collider, bullet.definition.damage * damage_scale, attacker_peer_id, penetration_left, source)


## The penetration a bullet has left after going through the actor behind this hitbox, or 0 when
## it ends there: armor on the hit part stopped some of it, or it can't get through the body as
## well. Also 0 when the hitbox belongs to nothing with health (a wall). Call before the hit, while
## the armor is as the bullet met it.
func get_exit_penetration(collider: Object, penetration: float) -> float:
	var hitbox := collider as Node3D
	if hitbox == null or not is_damageable_hitbox(hitbox):
		return 0.0
	var target := resolve_hitbox_target(hitbox)
	if not target.get_node_or_null("Health") is HealthComponent:
		return 0.0
	var armor_class := get_hitbox_armor_class(hitbox)
	if ArmorComponent.get_let_through(penetration, armor_class) < 1.0:
		return 0.0
	return maxf(penetration - (armor_class + BODY_CLASS) * ArmorComponent.PENETRATION_PER_CLASS, 0.0)


## The class of the armor worn over a hitbox; 0 for none.
func get_hitbox_armor_class(hitbox: Node3D) -> int:
	var armor := resolve_hitbox_target(hitbox).get_node_or_null("Armor") as ArmorComponent
	return armor.get_armor_class(get_hitbox_body_part(hitbox)) if armor != null else 0


## Every collision object of the actor a hitbox belongs to (its body and all its hitboxes), so a
## bullet going through it doesn't hit it again.
func get_actor_collision_rids(collider: Object) -> Array[RID]:
	var rids: Array[RID] = []
	var hitbox := collider as Node3D
	if hitbox == null:
		return rids
	var target := resolve_hitbox_target(hitbox)
	if target is CollisionObject3D:
		rids.append((target as CollisionObject3D).get_rid())
	for node in target.find_children("*", "CollisionObject3D", true, false):
		rids.append((node as CollisionObject3D).get_rid())
	return rids


## False for a player's movement body: bullets hurt players through their body-part hitboxes.
static func is_damageable_hitbox(hitbox: Node3D) -> bool:
	return not (hitbox is CharacterBody3D and hitbox.has_node("Health") and not hitbox.is_in_group("bots"))


## Damages whatever a hitbox belongs to. Player body-part hitboxes use their damage multiplier.
## Worn armor stops what the penetration can't get through; the default ignores armor.
func apply_hitbox_damage(
	collider: Object, base_damage: float, attacker_peer_id: int = 0, penetration: float = INF, source: String = ""
) -> bool:
	if not multiplayer.is_server() or collider == null:
		return false
	var hitbox := collider as Node3D
	if hitbox == null:
		return false
	if not is_damageable_hitbox(hitbox):
		return false
	var target := resolve_hitbox_target(hitbox)
	var health := target.get_node_or_null("Health") as HealthComponent
	if health == null or not can_attacker_damage(target, attacker_peer_id):
		return false
	var multiplier := 1.0
	if hitbox is Area3D and hitbox.is_in_group("player_hitboxes"):
		multiplier = float(hitbox.get_meta("damage_multiplier", 1.0))
	var final_damage := base_damage * multiplier
	# Read before the hit wears the armor down.
	var armor := target.get_node_or_null("Armor") as ArmorComponent
	var was_stopped := armor != null and armor.can_stop_bullet(get_hitbox_body_part(hitbox), final_damage, penetration)
	var damage_applied := false
	var body_part := get_hitbox_body_part(hitbox)
	if health.body_part_health.has(body_part):
		damage_applied = health.apply_body_part_damage(body_part, final_damage, penetration)
	else:
		damage_applied = health.apply_damage(final_damage)
	if not damage_applied:
		return false
	# A hit that doesn't say what made it (a knife slash) counts as what the attacker holds.
	remember_source(target, source if not source.is_empty() else get_held_source(attacker_peer_id))
	if hitbox.is_in_group("player_hitboxes"):
		print("%s hit %s for %.1f damage (x%.2f)" % [hitbox.name, target.name, final_damage, multiplier])
	var bleeding := target.get_node_or_null("Bleeding") as BleedingComponent
	# A bullet the armor stopped bruises but opens no wound.
	if bleeding != null and not was_stopped:
		bleeding.roll_bleed(body_part, light_bleed_chance, heavy_bleed_chance, attacker_peer_id)
	finish_hit(target, attacker_peer_id)
	return true


## One tick of a bleed. A death counts for whoever caused the bleed.
func apply_bleed_damage(target: Node3D, body_part: String, amount: float, attacker_peer_id: int) -> void:
	var health := target.get_node_or_null("Health") as HealthComponent
	if health != null and health.apply_body_part_damage(body_part, amount):
		finish_hit(target, attacker_peer_id)


## Drops one player body part to 0 health (a blast); lethal for the head and torso. Returns false if nothing changed.
func destroy_hitbox_body_part(hitbox: Node3D, attacker_peer_id: int = 0, source: String = "") -> bool:
	if not multiplayer.is_server() or hitbox == null:
		return false
	var target := resolve_hitbox_target(hitbox)
	var health := target.get_node_or_null("Health") as HealthComponent
	if health == null or not can_attacker_damage(target, attacker_peer_id):
		return false
	if not health.destroy_body_part(get_hitbox_body_part(hitbox)):
		return false
	remember_source(target, source)
	finish_hit(target, attacker_peer_id)
	return true


## Takes a bot (or any other actor) straight to elimination.
func kill_actor(target: Node3D, attacker_peer_id: int = 0, source: String = "") -> bool:
	if not multiplayer.is_server() or target == null:
		return false
	var health := target.get_node_or_null("Health") as HealthComponent
	if health == null or not can_attacker_damage(target, attacker_peer_id) or not health.kill():
		return false
	remember_source(target, source)
	finish_hit(target, attacker_peer_id)
	return true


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
		if target.has_method("fall_down"):
			target.rpc("fall_down", (target as CharacterBody3D).velocity, CharacterRig.get_push(players.get_player(attacker_peer_id), target))
		get_node("../World/Bots").remove_bot(int(target.get("bot_id")))
	else:
		match_director.eliminate_player(target_state.peer_id)
		players.eliminate_player(target_state.peer_id, attacker_peer_id)


## What last hurt an actor (see LAST_HIT_META); "" when the hit didn't say.
static func remember_source(target: Node, source: String) -> void:
	if target != null:
		target.set_meta(LAST_HIT_META, source)


## The source of the last hit on an actor, or "".
static func get_last_hit_source(target: Node) -> String:
	return str(target.get_meta(LAST_HIT_META, "")) if target != null else ""


## The item id in an attacking player's hand ("knife_m9"), or "".
func get_held_source(attacker_peer_id: int) -> String:
	var attacker := players.get_player(attacker_peer_id) if attacker_peer_id != 0 else null
	var equipment := attacker.get_node_or_null("Equipment") as EquipmentController if attacker != null else null
	if equipment == null or equipment.inventory == null:
		return ""
	return equipment.get_item_in(equipment.inventory.selected_slot)
