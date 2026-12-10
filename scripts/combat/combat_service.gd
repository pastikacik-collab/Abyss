class_name CombatService
extends Node
## Resolves hits on the server; clients can request a shot but cannot report hits.

const MAX_CLIENT_MUZZLE_OFFSET := 1.5
const MIN_AIM_PITCH := deg_to_rad(-75.0)
const MAX_AIM_PITCH := deg_to_rad(75.0)

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var match_director: MatchDirector = get_node("../MatchDirector")
@onready var projectile_service: ProjectileService = get_node("../World/ProjectileService")


func fire_for_peer(peer_id: int) -> bool:
	if not multiplayer.is_server():
		return false
	var fired := resolve_fire(peer_id)
	if fired:
		var shooter := players.get_player(peer_id)
		if shooter != null:
			shooter.call("apply_weapon_recoil")
	return fired


@rpc("any_peer", "call_remote", "reliable")
func request_fire(
	client_shot_id: int,
	client_muzzle_position: Vector3,
	client_yaw: float,
	client_pitch: float
) -> void:
	if not multiplayer.is_server():
		return
	var peer_id := multiplayer.get_remote_sender_id()
	var shooter := players.get_player(peer_id)
	if (
		shooter == null
		or not is_finite(client_yaw)
		or not is_finite(client_pitch)
		or client_shot_id <= 0
	):
		projectile_service.reject_client_shot.rpc_id(peer_id, client_shot_id)
		return
	shooter.rotation.y = wrapf(client_yaw, -PI, PI)
	shooter.set("server_aim_pitch", clampf(client_pitch, MIN_AIM_PITCH, MAX_AIM_PITCH))
	shooter.call("set_head_aim_pitch", float(shooter.get("server_aim_pitch")))
	var accepted := resolve_fire(peer_id, client_muzzle_position, true, client_shot_id)
	if accepted:
		shooter.call("apply_weapon_recoil", client_shot_id)
	sync_weapon_ammo(peer_id, shooter.get_node("Torso/Armature/Skeleton3D/left_hand_bone/Weapon") as WeaponController)
	if not accepted:
		projectile_service.reject_client_shot.rpc_id(peer_id, client_shot_id)


@rpc("any_peer", "call_remote", "reliable")
func request_reload() -> void:
	if not multiplayer.is_server():
		return
	var player := players.get_player(multiplayer.get_remote_sender_id())
	if player == null:
		return
	var weapon := player.get_node("Torso/Armature/Skeleton3D/left_hand_bone/Weapon") as WeaponController
	if weapon.reload():
		weapon.broadcast_reload_sound(multiplayer.get_remote_sender_id())
		player.call("play_reload_animation_for_all")
	sync_weapon_ammo(multiplayer.get_remote_sender_id(), weapon)


func sync_weapon_ammo(peer_id: int, weapon: WeaponController) -> void:
	if weapon == null or peer_id == multiplayer.get_unique_id():
		return
	sync_client_weapon_ammo.rpc_id(peer_id, peer_id, weapon.get_ammo_snapshot())


@rpc("authority", "call_remote", "reliable")
func sync_client_weapon_ammo(peer_id: int, snapshot: Dictionary) -> void:
	if multiplayer.is_server() or peer_id != multiplayer.get_unique_id():
		return
	var player := players.get_player(peer_id)
	if player == null:
		return
	var weapon := player.get_node("Torso/Armature/Skeleton3D/left_hand_bone/Weapon") as WeaponController
	weapon.apply_client_ammo_snapshot(snapshot)


func resolve_fire(
	peer_id: int,
	client_muzzle_position: Vector3 = Vector3.ZERO,
	use_client_muzzle_position: bool = false,
	client_shot_id: int = 0
) -> bool:
	var shooter := players.get_player(peer_id)
	if shooter == null:
		return false
	var shooter_state := shooter.get_node("State") as PlayerState
	if not shooter_state.is_active():
		return false
	var weapon := shooter.get_node("Torso/Armature/Skeleton3D/left_hand_bone/Weapon") as WeaponController
	if not projectile_service.can_spawn_projectile():
		return false
	var muzzle := shooter.get_node("Torso/Armature/Skeleton3D/left_hand_bone/Weapon/rifle_AR15/muzzle") as Node3D
	var muzzle_position: Vector3 = muzzle.global_position
	if use_client_muzzle_position:
		if (
			not client_muzzle_position.is_finite()
			or client_muzzle_position.distance_to(muzzle_position) > MAX_CLIENT_MUZZLE_OFFSET
		):
			return false
		muzzle_position = client_muzzle_position
	var bullet := weapon.fire()
	if bullet == null:
		return false
	var aim_direction: Vector3 = -muzzle.global_transform.basis.z.normalized()
	var excluded_rids: Array[RID] = [shooter.get_rid()]
	for hitbox_node in shooter.find_children("*", "Area3D", true, false):
		var hitbox := hitbox_node as Area3D
		if hitbox != null and hitbox.is_in_group("player_hitboxes"):
			excluded_rids.append(hitbox.get_rid())
	var projectile_id := projectile_service.spawn_projectile(
		peer_id,
		bullet,
		muzzle_position,
		aim_direction,
		excluded_rids,
		client_shot_id
	)
	if projectile_id < 0:
		return false
	weapon.broadcast_shot_sound(peer_id)
	return true


func apply_projectile_hit(collider: Object, bullet: BulletInstance, damage_scale: float) -> bool:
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
			players.eliminate_player(target_state.peer_id)
	return true
