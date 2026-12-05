class_name CombatService
extends Node
## Resolves hits on the server; clients can request a shot but cannot report hits.

const DAMAGE_PER_HIT := 25.0
const FIRE_COOLDOWN_MSEC := 250
const MAX_RANGE := 100.0

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var match_director: MatchDirector = get_node("../MatchDirector")

var last_fire_time: Dictionary[int, int] = {}


func fire_for_peer(peer_id: int) -> bool:
	if not multiplayer.is_server():
		return false
	return resolve_fire(peer_id)


@rpc("any_peer", "call_remote", "reliable")
func request_fire() -> void:
	if not multiplayer.is_server():
		return
	resolve_fire(multiplayer.get_remote_sender_id())


func resolve_fire(peer_id: int) -> bool:
	var now := Time.get_ticks_msec()
	if now - last_fire_time.get(peer_id, -FIRE_COOLDOWN_MSEC) < FIRE_COOLDOWN_MSEC:
		return false
	var shooter := players.get_player(peer_id)
	if shooter == null:
		return false
	var shooter_state := shooter.get_node("State") as PlayerState
	if not shooter_state.is_active():
		return false
	last_fire_time[peer_id] = now
	var ray_start: Vector3 = shooter.global_position + Vector3.UP * 1.4
	var pitch := float(shooter.get("server_aim_pitch")) + deg_to_rad(-10.0)
	var local_direction := Vector3(0.0, sin(pitch), -cos(pitch))
	var aim_direction: Vector3 = shooter.global_transform.basis * local_direction
	var ray_end: Vector3 = ray_start + aim_direction * MAX_RANGE
	var query := PhysicsRayQueryParameters3D.create(ray_start, ray_end)
	query.collide_with_areas = true
	var shooter_head_hitbox := shooter.get_node("Head/HeadHitbox") as Area3D
	query.exclude = [shooter.get_rid(), shooter_head_hitbox.get_rid()]
	var hit := shooter.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return true
	var hitbox := hit.collider as Node3D
	if hitbox == null:
		return true
	var target := hitbox
	if hitbox.is_in_group("head_hitboxes"):
		target = hitbox.get_parent().get_parent() as Node3D
	var health := target.get_node_or_null("Health") as HealthComponent
	if health == null:
		return true
	if health.apply_damage(DAMAGE_PER_HIT):
		var target_state := target.get_node_or_null("State") as PlayerState
		if target_state != null and target_state.status == PlayerState.LifeStatus.ELIMINATED:
			if target.is_in_group("bots"):
				get_node("../World/Bots").remove_bot(int(target.get("bot_id")))
			else:
				match_director.eliminate_player(target_state.peer_id)
				players.remove_player(target_state.peer_id)
	return true
