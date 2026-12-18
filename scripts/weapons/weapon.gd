class_name Weapon
extends Equippable
## A held gun owns its muzzle, ammo, firing cadence, audio, reload, and recoil. Its tuning is a
## WeaponDefinition (also the item's data); the EquipmentController keeps one per hotbar slot.

const MAX_CLIENT_MUZZLE_OFFSET := 1.5
const BRASS_CASING_SCENE: PackedScene = preload("res://scenes/weapons/brass_casing.tscn")

@export var definition: WeaponDefinition
@export_node_path("Node3D") var muzzle_path: NodePath = NodePath("muzzle")
@export_range(0.0, 0.6, 0.01) var casing_ejection_force := 0.06

var loaded_magazine: WeaponMagazine
var reserve_magazines: Array[WeaponMagazine] = []
var chambered_round: BulletInstance
var last_fire_time_msec := -1
var loadout_initialized := false
var client_ammo_known := false
var client_chambered_round := false
var client_magazine_rounds := 0
var client_reserve_magazines: Array[int] = []
var last_client_fire_time_msec := -1
var next_client_shot_id := 1
var shot_audio_random := RandomNumberGenerator.new()
## ShotAudio's volume and pitch as set in the weapon scene. Each shot varies slightly around them.
var shot_base_volume_db: float = 0.0
var shot_base_pitch_scale: float = 1.0

@onready var muzzle: Node3D = get_node_or_null(muzzle_path) as Node3D
@onready var ejection_port: Node3D = get_node_or_null("ejection_port") as Node3D
@onready var shot_audio: AudioStreamPlayer3D = get_node_or_null("ShotAudio") as AudioStreamPlayer3D
@onready var reload_audio: AudioStreamPlayer3D = get_node_or_null("ReloadAudio") as AudioStreamPlayer3D
@onready var projectile_service: ProjectileService = get_node("/root/GameRoot/World/ProjectileService")


func _ready() -> void:
	if definition == null and item != null:
		definition = item.data as WeaponDefinition
	shot_audio_random.randomize()
	if shot_audio != null:
		shot_base_volume_db = shot_audio.volume_db
		shot_base_pitch_scale = shot_audio.pitch_scale
	if multiplayer.is_server():
		initialize_starter_loadout()
	else:
		initialize_client_ammo_prediction()
	if muzzle == null:
		push_error("Weapon %s has no muzzle at %s" % [name, muzzle_path])


func supports_ads() -> bool:
	return true


## Left click fires (held for automatic weapons), R reloads.
func handle_owner_input(input: EquipInput) -> void:
	if is_automatic():
		if input.primary_down and (multiplayer.is_server() or can_client_fire()):
			press_trigger()
	elif input.primary_pressed:
		press_trigger()
	if input.reload_pressed:
		request_reload()


func initialize_starter_loadout() -> bool:
	if not multiplayer.is_server() or loadout_initialized or definition == null or definition.bullet == null:
		return false
	loaded_magazine = create_filled_magazine()
	for index in range(definition.starting_reserve_magazines):
		reserve_magazines.append(create_filled_magazine())
	chambered_round = loaded_magazine.take_round()
	loadout_initialized = true
	return true


## Server-side check that the wielder has this weapon out (its hotbar slot is selected). A gun
## outside the equipment system (standalone tests) counts as out.
func is_equipped_by(wielder: Node) -> bool:
	if wielder == null:
		return false
	if equipment == null:
		return true
	return is_active and equipment.player == wielder


func is_automatic() -> bool:
	return definition != null and definition.fire_mode == WeaponDefinition.FireMode.AUTOMATIC


func can_client_fire(now_msec: int = -1) -> bool:
	if not client_ammo_known:
		initialize_client_ammo_prediction()
	if not client_ammo_known or not client_chambered_round or definition == null:
		return false
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	var fire_interval_msec := 60000.0 / maxf(definition.fire_rate_rpm, 1.0)
	return (
		last_client_fire_time_msec < 0
		or float(now_msec - last_client_fire_time_msec) >= fire_interval_msec
	)


func press_trigger() -> bool:
	var wielder := get_wielder()
	if wielder == null or muzzle == null or definition == null:
		return false
	if multiplayer.is_server():
		return fire_authoritatively(
			0,
			muzzle.global_position,
			float(wielder.call("get_effective_aim_yaw")),
			float(wielder.call("get_effective_aim_pitch"))
		)
	if not consume_client_round():
		return false
	var shot_id := next_client_shot_id
	next_client_shot_id += 1
	play_local_shot_sound()
	var bullet_definition := definition.bullet
	if bullet_definition != null:
		var aim_direction: Vector3 = -muzzle.global_transform.basis.z.normalized()
		projectile_service.create_predicted_projectile_visual(
			shot_id,
			int(wielder.get("peer_id")),
			muzzle.global_position,
			aim_direction * bullet_definition.muzzle_velocity,
			bullet_definition.gravity_scale,
			bullet_definition.maximum_range
		)
	request_fire.rpc_id(
		1,
		shot_id,
		muzzle.global_position,
		float(wielder.call("get_effective_aim_yaw")),
		float(wielder.call("get_effective_aim_pitch"))
	)
	_request_wielder_recoil(wielder, shot_id)
	return true


@rpc("any_peer", "call_remote", "reliable")
func request_fire(
	client_shot_id: int,
	client_muzzle_position: Vector3,
	client_yaw: float,
	client_pitch: float
) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var wielder := get_wielder()
	if (
		wielder == null
		or int(wielder.get("peer_id")) != sender_id
		or client_shot_id <= 0
		or not is_finite(client_yaw)
		or not is_finite(client_pitch)
	):
		projectile_service.reject_client_shot.rpc_id(sender_id, client_shot_id)
		return
	var accepted := fire_authoritatively(
		client_shot_id,
		client_muzzle_position,
		client_yaw,
		client_pitch
	)
	if not accepted:
		projectile_service.reject_client_shot.rpc_id(sender_id, client_shot_id)
	sync_client_ammo.rpc_id(sender_id, get_ammo_snapshot())


func fire_authoritatively(
	client_shot_id: int = 0,
	client_muzzle_position: Vector3 = Vector3.ZERO,
	client_yaw: float = 0.0,
	client_pitch: float = 0.0
) -> bool:
	if not multiplayer.is_server() or muzzle == null or definition == null or definition.bullet == null:
		return false
	var wielder := get_wielder()
	if wielder == null or not (wielder.get_node("State") as PlayerState).is_active():
		return false
	if not is_equipped_by(wielder):
		return false
	if not projectile_service.can_spawn_projectile():
		return false
	if client_shot_id > 0:
		if not client_muzzle_position.is_finite():
			return false
		wielder.call("apply_requested_aim", client_yaw, client_pitch)
		if client_muzzle_position.distance_to(muzzle.global_position) > MAX_CLIENT_MUZZLE_OFFSET:
			return false
	var origin := muzzle.global_position
	var direction: Vector3 = -muzzle.global_transform.basis.z.normalized()
	if not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.0001:
		return false
	var fired_round := take_authoritative_round()
	if fired_round == null:
		return false
	var excluded_rids: Array[RID] = [wielder.get_rid()]
	for hitbox_node in wielder.find_children("*", "Area3D", true, false):
		var hitbox := hitbox_node as Area3D
		if hitbox != null and hitbox.is_in_group("player_hitboxes"):
			excluded_rids.append(hitbox.get_rid())
	var generated_shot_id := client_shot_id if client_shot_id > 0 else next_client_shot_id
	if client_shot_id <= 0:
		next_client_shot_id += 1
	var projectile_id := projectile_service.spawn_projectile(
		int(wielder.get("peer_id")),
		fired_round,
		origin,
		direction,
		excluded_rids,
		client_shot_id
	)
	if projectile_id < 0:
		return false
	broadcast_shot_sound(int(wielder.get("peer_id")))
	_request_wielder_recoil(wielder, generated_shot_id)
	return true


func take_authoritative_round(now_msec: int = -1) -> BulletInstance:
	if not multiplayer.is_server() or not loadout_initialized or chambered_round == null:
		return null
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	var fire_interval_msec := 60000.0 / maxf(definition.fire_rate_rpm, 1.0)
	if last_fire_time_msec >= 0 and float(now_msec - last_fire_time_msec) < fire_interval_msec:
		return null
	var fired_round := chambered_round
	chambered_round = loaded_magazine.take_round() if loaded_magazine != null else null
	last_fire_time_msec = now_msec
	return fired_round


func request_reload() -> bool:
	var wielder := get_wielder()
	if wielder == null:
		return false
	if multiplayer.is_server():
		return reload_authoritatively(int(wielder.get("peer_id")))
	if not predict_client_reload():
		return false
	play_local_reload_sound()
	request_reload_from_client.rpc_id(1)
	return true


@rpc("any_peer", "call_remote", "reliable")
func request_reload_from_client() -> void:
	if not multiplayer.is_server():
		return
	var wielder := get_wielder()
	var sender_id := multiplayer.get_remote_sender_id()
	if wielder == null or int(wielder.get("peer_id")) != sender_id:
		return
	reload_authoritatively(sender_id)
	sync_client_ammo.rpc_id(sender_id, get_ammo_snapshot())


func reload_authoritatively(owner_peer_id: int) -> bool:
	if not multiplayer.is_server() or not loadout_initialized or reserve_magazines.is_empty():
		return false
	var reloading_wielder := get_wielder()
	if reloading_wielder != null and not is_equipped_by(reloading_wielder):
		return false
	var replacement_magazine := reserve_magazines.pop_front() as WeaponMagazine
	if loaded_magazine != null and loaded_magazine.get_round_count() > 0:
		reserve_magazines.append(loaded_magazine)
	loaded_magazine = replacement_magazine
	if chambered_round == null:
		chambered_round = loaded_magazine.take_round()
	broadcast_reload_sound(owner_peer_id)
	var wielder := get_wielder()
	if wielder != null:
		wielder.call("play_reload_animation_for_all")
	return true


func _request_wielder_recoil(wielder: CharacterBody3D, shot_id: int) -> void:
	if wielder.has_method("apply_weapon_recoil"):
		wielder.call(
			"apply_weapon_recoil",
			shot_id,
			definition.vertical_recoil_degrees,
			definition.horizontal_recoil_degrees
		)


func initialize_client_ammo_prediction() -> bool:
	if client_ammo_known or definition == null or definition.bullet == null:
		return false
	client_chambered_round = definition.magazine_capacity > 0
	client_magazine_rounds = maxi(definition.magazine_capacity - 1, 0)
	client_reserve_magazines.clear()
	for index in range(definition.starting_reserve_magazines):
		client_reserve_magazines.append(definition.magazine_capacity)
	client_ammo_known = true
	return true


func consume_client_round(now_msec: int = -1) -> bool:
	if not can_client_fire(now_msec):
		return false
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	client_chambered_round = false
	if client_magazine_rounds > 0:
		client_magazine_rounds -= 1
		client_chambered_round = true
	last_client_fire_time_msec = now_msec
	return true


func predict_client_reload() -> bool:
	if not client_ammo_known or client_reserve_magazines.is_empty():
		return false
	var replacement_rounds: int = client_reserve_magazines.pop_front()
	if client_magazine_rounds > 0:
		client_reserve_magazines.append(client_magazine_rounds)
	client_magazine_rounds = replacement_rounds
	if not client_chambered_round and client_magazine_rounds > 0:
		client_magazine_rounds -= 1
		client_chambered_round = true
	return true


func get_ammo_snapshot() -> Dictionary:
	var reserve_counts: Array[int] = []
	for magazine in reserve_magazines:
		reserve_counts.append(magazine.get_round_count())
	return {
		"chambered": chambered_round != null,
		"magazine_rounds": loaded_magazine.get_round_count() if loaded_magazine != null else 0,
		"reserve_magazine_rounds": reserve_counts
	}


@rpc("authority", "call_remote", "reliable")
func sync_client_ammo(snapshot: Dictionary) -> void:
	if multiplayer.is_server():
		return
	client_chambered_round = bool(snapshot.get("chambered", false))
	client_magazine_rounds = int(snapshot.get("magazine_rounds", 0))
	client_reserve_magazines.clear()
	for reserve_rounds in snapshot.get("reserve_magazine_rounds", []):
		client_reserve_magazines.append(int(reserve_rounds))
	client_ammo_known = true


func broadcast_shot_sound(owner_peer_id: int) -> void:
	play_local_shot_sound()
	play_shot_sound_for_peers.rpc(owner_peer_id)


@rpc("authority", "call_remote", "unreliable")
func play_shot_sound_for_peers(owner_peer_id: int) -> void:
	if owner_peer_id != multiplayer.get_unique_id():
		play_local_shot_sound()


func broadcast_reload_sound(owner_peer_id: int) -> void:
	play_local_reload_sound()
	play_reload_sound_for_peers.rpc(owner_peer_id)


@rpc("authority", "call_remote", "unreliable")
func play_reload_sound_for_peers(owner_peer_id: int) -> void:
	if owner_peer_id != multiplayer.get_unique_id():
		play_local_reload_sound()


func play_local_shot_sound() -> void:
	spawn_brass_casing()
	if is_instance_valid(shot_audio) and DisplayServer.get_name() != "headless" and shot_audio.stream != null:
		var variation := get_shot_audio_variation(shot_audio_random)
		shot_audio.pitch_scale = shot_base_pitch_scale * variation.x
		shot_audio.volume_db = shot_base_volume_db + variation.y
		shot_audio.play()


## Per-shot variety so repeated shots don't sound identical: x is a pitch multiplier, y a volume
## offset in dB. Applied around the scene's own settings, never instead of them.
static func get_shot_audio_variation(random: RandomNumberGenerator) -> Vector2:
	return Vector2(random.randf_range(0.96, 1.04), random.randf_range(-1.2, 1.2))


func spawn_brass_casing() -> void:
	if DisplayServer.get_name() == "headless" or muzzle == null:
		return
	var effect_parent := get_tree().current_scene
	if effect_parent == null:
		effect_parent = get_tree().root
	var casing := BRASS_CASING_SCENE.instantiate() as RigidBody3D
	effect_parent.add_child(casing)
	var wielder := get_wielder()
	if wielder != null:
		casing.add_collision_exception_with(wielder)
	var ejection_transform := ejection_port.global_transform if is_instance_valid(ejection_port) else muzzle.global_transform
	var weapon_basis := ejection_transform.basis
	var ejection_position := ejection_transform.origin
	if not is_instance_valid(ejection_port):
		ejection_position += weapon_basis.x * 0.12 + weapon_basis.y * 0.02 + weapon_basis.z * 0.2
	casing.global_transform = Transform3D(
		weapon_basis,
		ejection_position
	)
	var eject_direction := (
		weapon_basis.x * shot_audio_random.randf_range(1.4, 2.2)
		+ weapon_basis.y * shot_audio_random.randf_range(0.8, 1.6)
		+ weapon_basis.z * shot_audio_random.randf_range(-0.2, 0.5)
	).normalized()
	var eject_force := casing_ejection_force * shot_audio_random.randf_range(0.75, 1.25)
	casing.apply_central_impulse(eject_direction * eject_force)
	casing.apply_torque_impulse(Vector3(
		shot_audio_random.randf_range(-0.14, 0.14),
		shot_audio_random.randf_range(-0.14, 0.14),
		shot_audio_random.randf_range(-0.14, 0.14)
	))


func play_local_reload_sound() -> void:
	if is_instance_valid(reload_audio) and DisplayServer.get_name() != "headless" and reload_audio.stream != null:
		reload_audio.play()


func create_filled_magazine() -> WeaponMagazine:
	var magazine := WeaponMagazine.new(definition.magazine_capacity)
	for index in range(definition.magazine_capacity):
		magazine.load_round(definition.bullet)
	return magazine
