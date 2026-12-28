class_name Firearm
extends Equippable
## A held gun: muzzle, audio, brass, recoil, and the network side of firing and reloading. Its rules
## (cadence, burst, manual action, magazine or single-round feed, timed reloads) live in a
## FirearmMechanism, run by the server and, for prediction, by the owning client. Its tuning is a
## WeaponDefinition. Its loaded rounds are saved into its inventory slot, so they stay with the item.

## A client's shot is refused when its muzzle is further than this from anywhere the server had it
## in the last moments.
const MAX_CLIENT_MUZZLE_OFFSET := 1.5
## Up to this far the bullet starts right where the client says; further, at the nearest place the
## server had the muzzle.
const TRUSTED_MUZZLE_OFFSET := 0.5
## Most a client's shot may arrive ahead of the fire-rate interval (network jitter).
const CLIENT_SHOT_EARLY_TOLERANCE_MSEC := 40
## How long a client's shots may be held up by packet loss and still all count when they arrive
## together (see FirearmMechanism.fire).
const CLIENT_SHOT_LATE_CREDIT_MSEC := 250
const BRASS_CASING_SCENE: PackedScene = preload("res://scenes/weapons/brass_casing.tscn")

@export var definition: WeaponDefinition
@export_node_path("Node3D") var muzzle_path: NodePath = NodePath("muzzle")
## Tip of the front sight post. Aimed shots follow the eye's line over it; without one they go
## straight out of the barrel.
@export_node_path("Node3D") var front_sight_path: NodePath = NodePath("front_sight")
@export_range(0.0, 0.6, 0.01) var casing_ejection_force := 0.06

## Chamber, magazine and timers: authoritative on the server, a prediction on the owner.
var mechanism: FirearmMechanism
## Rounds to reload from when the gun isn't in an inventory (standalone tests and props).
var standalone_reserve: int = 0
## Shots still to fire in the current burst.
var burst_remaining: int = 0
## Also numbers the owner's reload requests, so the server can say which action it has got to.
var next_client_shot_id := 1
## Server: the last shot or reload request of the owner it has dealt with.
var last_client_action_id: int = 0
## Server: why the last shot was refused.
var last_refusal: ShotLog.Refusal = ShotLog.Refusal.NONE
var next_round_serial := 1
var shot_audio_random := RandomNumberGenerator.new()
## ShotAudio's volume and pitch as set in the weapon scene. Each shot varies slightly around them.
var shot_base_volume_db: float = 0.0
var shot_base_pitch_scale: float = 1.0

@onready var muzzle: Node3D = get_node_or_null(muzzle_path) as Node3D
@onready var front_sight: Node3D = get_node_or_null(front_sight_path) as Node3D
@onready var ejection_port: Node3D = get_node_or_null("ejection_port") as Node3D
@onready var shot_audio: AudioStreamPlayer3D = get_node_or_null("ShotAudio") as AudioStreamPlayer3D
@onready var reload_audio: AudioStreamPlayer3D = get_node_or_null("ReloadAudio") as AudioStreamPlayer3D
@onready var projectile_service: ProjectileService = get_node("/root/GameRoot/World/ProjectileService")


func _ready() -> void:
	# The item's tuning wins over the scene's, so one gun scene can serve several items.
	if item != null and item.data is WeaponDefinition:
		definition = item.data as WeaponDefinition
	shot_audio_random.randomize()
	if shot_audio != null:
		shot_base_volume_db = shot_audio.volume_db
		shot_base_pitch_scale = shot_audio.pitch_scale
	mechanism = FirearmMechanism.new(definition)
	load_from_item()
	if muzzle == null:
		push_error("Firearm %s has no muzzle at %s" % [name, muzzle_path])


func _physics_process(_delta: float) -> void:
	advance(Time.get_ticks_msec())


func supports_ads() -> bool:
	return true


## Left click fires (held for automatic, once per burst for burst fire), R reloads.
func handle_owner_input(input: EquipInput) -> void:
	if definition == null:
		return
	var now := Time.get_ticks_msec()
	continue_burst(now)
	match definition.fire_mode:
		WeaponDefinition.FireMode.AUTOMATIC:
			if input.primary_down and mechanism.can_fire(now):
				press_trigger(now)
		WeaponDefinition.FireMode.BURST:
			if input.primary_pressed and burst_remaining <= 0 and press_trigger(now):
				burst_remaining = definition.burst_count - 1
		_:
			if input.primary_pressed:
				press_trigger(now)
	if input.reload_pressed:
		request_reload(now)


## Fires the next shot of a burst when the cadence allows; an empty gun ends the burst.
func continue_burst(now_msec: int) -> void:
	if burst_remaining <= 0:
		return
	if mechanism.chamber.is_empty() and mechanism.phase != FirearmMechanism.Phase.CYCLING:
		burst_remaining = 0
	elif mechanism.can_fire(now_msec) and press_trigger(now_msec):
		burst_remaining -= 1


## Finishes due reload and cycling steps: for real on the server, as a prediction on the owner.
func advance(now_msec: int) -> void:
	if mechanism == null or definition == null:
		return
	if multiplayer.is_server():
		if mechanism.update(now_msec, take_reserve):
			save_to_item()
			flush_inventory()
			send_snapshot_to_owner(now_msec)
	elif is_owned_locally() and mechanism.update(now_msec, take_reserve):
		save_to_item()


# --- Item state and ammo -----------------------------------------------------------------------

func get_inventory() -> ItemContainer:
	return equipment.inventory if equipment != null else null


## Loads the rounds saved in this gun's inventory slot; a new gun (no saved state) comes full.
func load_from_item() -> void:
	var inventory := get_inventory()
	var state := inventory.get_slot_state(slot_index) if inventory != null else {}
	if state.is_empty():
		mechanism.fill()
	else:
		mechanism.load_item_state(state)
	burst_remaining = 0


## Saves the loaded rounds into the inventory slot, so they go wherever the item goes. The server's
## copy is the real one; the owner keeps its prediction there too, so a server refill shows up as
## a change.
func save_to_item() -> void:
	var inventory := get_inventory()
	if inventory != null and (multiplayer.is_server() or is_owned_locally()):
		inventory.set_slot_state(slot_index, mechanism.to_item_state())


## The server replaced the saved state (respawn refill): reload it.
func on_state_replaced() -> void:
	load_from_item()


func on_unequipped() -> void:
	burst_remaining = 0
	if mechanism != null and mechanism.cancel_reload():
		save_to_item()


## Matching ammo carried (server: the truth; owner: its synced, predicted copy).
func get_reserve() -> int:
	if equipment != null:
		return equipment.count_carried(mechanism.get_ammo_id())
	return standalone_reserve


## Takes up to `count` rounds of ammo from the backpack, then the hotbar. Returns how many it
## got. On the owner this edits its local copy as a prediction; the server's next sync corrects it.
func take_reserve(count: int) -> int:
	if equipment != null:
		return equipment.take_carried(mechanism.get_ammo_id(), count)
	var taken := clampi(count, 0, standalone_reserve)
	standalone_reserve -= taken
	return taken


func flush_inventory() -> void:
	if equipment != null:
		equipment.flush_carried()


# --- Firing ------------------------------------------------------------------------------------

## Server-side check that the wielder has this gun out (its hotbar slot is selected). A gun
## outside the equipment system (standalone tests) counts as out.
func is_equipped_by(wielder: Node) -> bool:
	if wielder == null:
		return false
	if equipment == null:
		return true
	return is_active and equipment.player == wielder


func is_owned_locally() -> bool:
	var wielder := get_wielder()
	return wielder != null and int(wielder.get("peer_id")) == multiplayer.get_unique_id()


func is_wielder_aiming(wielder: Node) -> bool:
	var property := "server_ads_active" if multiplayer.is_server() else "ads_active"
	return wielder != null and property in wielder and bool(wielder.get(property))


## Direction a shot leaves the muzzle: straight down the barrel. The gun knows nothing of the
## camera; the animations keep the barrel parallel to the view.
func get_fire_direction(_wielder: Node = null, _bullet_definition: BulletDefinition = null) -> Vector3:
	return -muzzle.global_transform.basis.z.normalized()


func get_spread_degrees(aiming: bool) -> float:
	return definition.ads_spread_degrees if aiming else definition.spread_degrees


func press_trigger(now_msec: int = -1) -> bool:
	var wielder := get_wielder()
	if wielder == null or muzzle == null or definition == null:
		return false
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	if multiplayer.is_server():
		return fire_authoritatively(
			0,
			muzzle.global_position,
			float(wielder.call("get_effective_aim_yaw")),
			float(wielder.call("get_effective_aim_pitch")),
			now_msec
		)
	var fired_round := mechanism.fire(now_msec)
	if fired_round.is_empty():
		return false
	save_to_item()
	var shot_id := next_client_shot_id
	next_client_shot_id += 1
	play_local_shot_sound()
	var bullet_definition := definition.get_bullet_for(fired_round)
	if bullet_definition != null:
		var peer := int(wielder.get("peer_id"))
		var forward := get_fire_direction(wielder, bullet_definition)
		var directions := get_shot_directions(
			forward, get_spread_degrees(is_wielder_aiming(wielder)), definition.projectiles_per_shot, peer, shot_id
		)
		for pellet in range(directions.size()):
			projectile_service.create_predicted_projectile_visual(
				shot_id,
				peer,
				muzzle.global_position,
				directions[pellet] * bullet_definition.muzzle_velocity,
				bullet_definition.gravity_scale,
				bullet_definition.maximum_range,
				pellet
			)
	request_fire.rpc_id(
		1,
		shot_id,
		muzzle.global_position,
		float(wielder.call("get_effective_aim_yaw")),
		float(wielder.call("get_effective_aim_pitch")),
		projectile_service.get_view_tick(wielder, muzzle.global_position, get_fire_direction(wielder))
	)
	_request_wielder_recoil(wielder, shot_id)
	return true


@rpc("any_peer", "call_remote", "reliable")
func request_fire(
	client_shot_id: int,
	client_muzzle_position: Vector3,
	client_yaw: float,
	client_pitch: float,
	view_tick: float = 0.0
) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var wielder := get_wielder()
	projectile_service.shot_log.count_shot(sender_id)
	if (
		wielder == null
		or int(wielder.get("peer_id")) != sender_id
		or client_shot_id <= 0
		or not is_finite(client_yaw)
		or not is_finite(client_pitch)
	):
		projectile_service.log_refused_shot(sender_id, get_kill_source(), ShotLog.Refusal.BAD_REQUEST)
		projectile_service.reject_client_shot.rpc_id(sender_id, client_shot_id)
		return
	var accepted := fire_authoritatively(
		client_shot_id,
		client_muzzle_position,
		client_yaw,
		client_pitch,
		-1,
		view_tick
	)
	last_client_action_id = client_shot_id
	if not accepted:
		projectile_service.log_refused_shot(sender_id, get_kill_source(), last_refusal)
		projectile_service.reject_client_shot.rpc_id(sender_id, client_shot_id)
	send_snapshot(sender_id)


## view_tick: the server tick a client saw its target as of (HitboxHistory); 0 for the present.
## On false, last_refusal says why.
func fire_authoritatively(
	client_shot_id: int = 0,
	client_muzzle_position: Vector3 = Vector3.ZERO,
	client_yaw: float = 0.0,
	client_pitch: float = 0.0,
	now_msec: int = -1,
	view_tick: float = 0.0
) -> bool:
	if not multiplayer.is_server() or muzzle == null or definition == null or mechanism == null:
		return refuse_shot(ShotLog.Refusal.BAD_REQUEST)
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	var wielder := get_wielder()
	if wielder == null or not (wielder.get_node("State") as PlayerState).is_active():
		return refuse_shot(ShotLog.Refusal.NOT_ALIVE)
	if not is_equipped_by(wielder):
		return refuse_shot(ShotLog.Refusal.NOT_EQUIPPED)
	if equipment != null and not equipment.is_switch_done(-1, EquipmentController.SWITCH_SERVER_GRACE_MSEC):
		return refuse_shot(ShotLog.Refusal.SWITCHING)
	if not projectile_service.can_spawn_projectile():
		return refuse_shot(ShotLog.Refusal.TOO_MANY_PROJECTILES)
	var origin := muzzle.global_position
	if client_shot_id > 0:
		if not client_muzzle_position.is_finite():
			return refuse_shot(ShotLog.Refusal.BAD_REQUEST)
		wielder.call("apply_requested_aim", client_yaw, client_pitch)
		origin = get_client_shot_origin(wielder, client_muzzle_position)
		if not origin.is_finite():
			return refuse_shot(ShotLog.Refusal.MUZZLE_TOO_FAR)
	# A client's shots reach the server with network jitter: one arriving a little early is still
	# a shot the client fired on time, so it is allowed (the cadence still holds over time).
	var early_tolerance := get_client_shot_tolerance_msec(definition) if client_shot_id > 0 else 0
	if client_shot_id > 0:
		mechanism.finish_booked_cycle(now_msec, early_tolerance)
		if mechanism.is_reloading() and mechanism.update(now_msec + early_tolerance, take_reserve):
			save_to_item()
			flush_inventory()
	var bullet_definition := definition.get_bullet_for(mechanism.chamber)
	var forward := get_fire_direction(wielder, bullet_definition)
	if not origin.is_finite() or not forward.is_finite() or forward.length_squared() < 0.0001:
		return refuse_shot(ShotLog.Refusal.BAD_REQUEST)
	if bullet_definition == null:
		return refuse_shot(ShotLog.Refusal.EMPTY)
	var late_credit := CLIENT_SHOT_LATE_CREDIT_MSEC if client_shot_id > 0 else 0
	if mechanism.fire(now_msec, early_tolerance, late_credit).is_empty():
		return refuse_shot(get_mechanism_refusal())
	var fired_round := BulletInstance.new(bullet_definition, next_round_serial)
	next_round_serial += 1
	var shot_id := client_shot_id
	if shot_id <= 0:
		shot_id = next_client_shot_id
		next_client_shot_id += 1
	var peer := int(wielder.get("peer_id"))
	var excluded_rids: Array[RID] = [wielder.get_rid()]
	for hitbox_node in wielder.find_children("*", "Area3D", true, false):
		var hitbox := hitbox_node as Area3D
		if hitbox != null and hitbox.is_in_group("player_hitboxes"):
			excluded_rids.append(hitbox.get_rid())
	var directions := get_shot_directions(
		forward, get_spread_degrees(is_wielder_aiming(wielder)), definition.projectiles_per_shot, peer, shot_id
	)
	var rewind_ticks := projectile_service.history.get_rewind(view_tick)
	var spawned := 0
	for pellet in range(directions.size()):
		var projectile_id := projectile_service.spawn_projectile(
			peer, fired_round, origin, directions[pellet], excluded_rids, client_shot_id, pellet, get_kill_source(), rewind_ticks
		)
		if projectile_id >= 0:
			spawned += 1
	save_to_item()
	if spawned == 0:
		return refuse_shot(ShotLog.Refusal.TOO_MANY_PROJECTILES)
	last_refusal = ShotLog.Refusal.NONE
	broadcast_shot_sound(peer)
	_request_wielder_recoil(wielder, shot_id)
	return true


func refuse_shot(reason: ShotLog.Refusal) -> bool:
	last_refusal = reason
	return false


func get_mechanism_refusal() -> ShotLog.Refusal:
	if mechanism.is_reloading():
		return ShotLog.Refusal.RELOADING
	if mechanism.chamber.is_empty() and mechanism.phase != FirearmMechanism.Phase.CYCLING:
		return ShotLog.Refusal.EMPTY
	return ShotLog.Refusal.TOO_FAST


## Server: where a client's bullet starts. The owner sees their own body a little in the past too, so
## their muzzle is compared with where it has been in the last moments, not only with where it is now.
## Vector3.INF when it has been nowhere near.
func get_client_shot_origin(wielder: CharacterBody3D, client_muzzle: Vector3) -> Vector3:
	var server_muzzle := muzzle.global_position
	var nearest := projectile_service.history.get_nearest_past_point(wielder, server_muzzle, client_muzzle)
	var offset := nearest.distance_to(client_muzzle)
	if offset > MAX_CLIENT_MUZZLE_OFFSET:
		return Vector3.INF
	# Never from the far side of a wall: the eye of that moment must see the muzzle.
	var eye: Vector3 = wielder.call("get_eye_position") + nearest - server_muzzle
	if offset > TRUSTED_MUZZLE_OFFSET or projectile_service.is_blocked_by_world(eye, client_muzzle):
		return nearest
	return client_muzzle


## How early (ms) a client's shot may reach the server: up to 40 ms, never more than half the
## interval between shots.
static func get_client_shot_tolerance_msec(weapon_definition: WeaponDefinition) -> int:
	return mini(CLIENT_SHOT_EARLY_TOLERANCE_MSEC, floori(weapon_definition.get_shot_interval_msec() * 0.5))


## Where each projectile of one shot goes. Seeded by (shooter, shot, pellet), so the server and the
## shooter's prediction get the same pattern. No spread = straight down the barrel.
static func get_shot_directions(
	forward: Vector3,
	spread_degrees: float,
	count: int,
	peer_id: int,
	shot_id: int
) -> Array[Vector3]:
	var directions: Array[Vector3] = []
	var aim := forward.normalized()
	var side := aim.cross(Vector3.UP)
	if side.length_squared() < 0.0001:
		side = aim.cross(Vector3.RIGHT)
	side = side.normalized()
	var up := side.cross(aim).normalized()
	var max_angle := deg_to_rad(maxf(spread_degrees, 0.0))
	for pellet in range(maxi(count, 1)):
		if max_angle <= 0.0:
			directions.append(aim)
			continue
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([peer_id, shot_id, pellet])
		# sqrt keeps the pattern even across the cone instead of bunching at the centre.
		var angle := max_angle * sqrt(rng.randf())
		var around := rng.randf_range(0.0, TAU)
		var offset := side * cos(around) + up * sin(around)
		directions.append((aim * cos(angle) + offset * sin(angle)).normalized())
	return directions


func _request_wielder_recoil(wielder: CharacterBody3D, shot_id: int) -> void:
	if wielder.has_method("apply_weapon_recoil"):
		wielder.call(
			"apply_weapon_recoil",
			shot_id,
			definition.vertical_recoil_degrees,
			definition.horizontal_recoil_degrees
		)


# --- Reloading ---------------------------------------------------------------------------------

func request_reload(now_msec: int = -1) -> bool:
	var wielder := get_wielder()
	if wielder == null or mechanism == null:
		return false
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	if multiplayer.is_server():
		return reload_authoritatively(int(wielder.get("peer_id")), now_msec)
	if not mechanism.start_reload(now_msec, get_reserve()):
		return false
	burst_remaining = 0
	play_local_reload_sound()
	var action_id := next_client_shot_id
	next_client_shot_id += 1
	request_reload_from_client.rpc_id(1, action_id)
	return true


@rpc("any_peer", "call_remote", "reliable")
func request_reload_from_client(action_id: int = 0) -> void:
	if not multiplayer.is_server():
		return
	var wielder := get_wielder()
	var sender_id := multiplayer.get_remote_sender_id()
	if wielder == null or int(wielder.get("peer_id")) != sender_id:
		return
	last_client_action_id = action_id
	reload_authoritatively(sender_id)
	send_snapshot(sender_id)


## Server: starts a timed reload. The rounds come out of the inventory when it finishes.
func reload_authoritatively(owner_peer_id: int, now_msec: int = -1) -> bool:
	if not multiplayer.is_server() or mechanism == null:
		return false
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	var wielder := get_wielder()
	if wielder != null and not is_equipped_by(wielder):
		return false
	if equipment != null and not equipment.is_switch_done(-1, EquipmentController.SWITCH_SERVER_GRACE_MSEC):
		return false
	if not mechanism.start_reload(now_msec, get_reserve()):
		return false
	burst_remaining = 0
	broadcast_reload_sound(owner_peer_id)
	if wielder != null and wielder.has_method("play_reload_animation_for_all"):
		wielder.call("play_reload_animation_for_all", definition.reload_time)
	return true


# --- Owner sync --------------------------------------------------------------------------------

func get_ammo_snapshot(now_msec: int = -1) -> Dictionary:
	if mechanism == null:
		return {}
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	var snapshot := mechanism.to_snapshot(now_msec)
	snapshot["reserve"] = get_reserve()
	snapshot["action_id"] = last_client_action_id
	return snapshot


func send_snapshot_to_owner(now_msec: int = -1) -> void:
	var wielder := get_wielder()
	if wielder != null:
		send_snapshot(int(wielder.get("peer_id")), now_msec)


func send_snapshot(peer_id: int, now_msec: int = -1) -> void:
	if (
		not multiplayer.is_server()
		or not multiplayer.has_multiplayer_peer()
		or not is_inside_tree()
		or not peer_id in multiplayer.get_peers()
	):
		return
	sync_client_ammo.rpc_id(peer_id, get_ammo_snapshot(now_msec))


@rpc("authority", "call_remote", "reliable")
func sync_client_ammo(snapshot: Dictionary) -> void:
	if multiplayer.is_server() or mechanism == null:
		return
	# Sent before the server knew of our latest shot or reload: loading it would undo them. The
	# answer to the latest one is still on its way.
	var latest_action_id := next_client_shot_id - 1
	if int(snapshot.get("action_id", latest_action_id)) < latest_action_id:
		return
	var predicted_phase := mechanism.phase
	var predicted_end_msec := mechanism.phase_end_msec
	mechanism.load_snapshot(snapshot, Time.get_ticks_msec())
	# Our own timer started when we did, the server's only when it heard of it.
	if mechanism.phase == predicted_phase:
		mechanism.phase_end_msec = mini(mechanism.phase_end_msec, predicted_end_msec)
	save_to_item()


# --- Presentation ------------------------------------------------------------------------------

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


## What a kill by this gun counts as (CombatService.LAST_HIT_META): the item id in its slot, such
## as "pistol_makarov", else the name of its scene.
func get_kill_source() -> String:
	var inventory := get_inventory()
	var item_id := inventory.get_slot_item(slot_index) if inventory != null else ""
	return item_id if not item_id.is_empty() else scene_file_path.get_file().get_basename()
