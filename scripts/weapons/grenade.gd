class_name Grenade
extends RigidBody3D
## A thrown grenade. The server simulates its physics and fuse; clients follow replicated state.
## A frag explodes and is removed. A smoke grenade pops, pours out smoke for the definition's
## smoke_duration while it keeps rolling, and is then removed.
##
## Sounds are AudioStreamPlayer3D children of the grenade scene, each optional:
## FuseAudio plays as it is thrown (live grenades only), ImpactAudio on every bounce, SmokeAudio
## when a smoke grenade pops. The explosion sound lives in the explosion effect scene.

const STATE_SEND_INTERVAL := 1.0 / 20.0
const CLIENT_FOLLOW_SPEED := 18.0
## Seconds a dud (thrown with the pin in) lies around before it is cleaned up.
const DUD_LIFETIME := 30.0
## Bounces slower than this (m/s) make no sound; at IMPACT_LOUD_SPEED and up they play at full volume.
const IMPACT_MIN_SPEED := 1.0
const IMPACT_LOUD_SPEED := 8.0
## Quietest a soft bounce plays, relative to the ImpactAudio node's volume.
const IMPACT_QUIET_DB := -18.0
const IMPACT_MIN_INTERVAL_MSEC := 80

var grenade_id: int = 0
var owner_peer_id: int = 0
var fuse_remaining: float = 3.5
var definition: GrenadeDefinition
## False for a dud thrown with the pin still in: it never goes off.
var armed: bool = true
var dud_remaining: float = DUD_LIFETIME
## The fuse has run out (frag: blew up; smoke: is smoking).
var exploded: bool = false
var smoke_remaining: float = 0.0
var smoke_cloud: Node3D
var state_timer: float = 0.0
var target_position: Vector3 = Vector3.ZERO
var target_rotation: Quaternion = Quaternion.IDENTITY
var last_impact_msec: int = -100000
## Speed before this frame's physics step: by the time a contact is reported the bounce has
## already slowed the body, so the impact is judged on this.
var pre_step_speed: float = 0.0


func _ready() -> void:
	add_to_group("grenades")
	target_position = global_position
	target_rotation = quaternion
	if multiplayer.is_server():
		# Only the server simulates the body, so it hears the bounces and tells the clients.
		# body_shape_entered, not body_entered: Terrain3D's collision is a physics-server body
		# with no node, and body_entered only fires for bodies that have one.
		contact_monitor = true
		max_contacts_reported = maxi(max_contacts_reported, 4)
		body_shape_entered.connect(_on_body_shape_entered)
	else:
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true
	if armed:
		Sounds.play_child(self, &"FuseAudio")


func _physics_process(delta: float) -> void:
	if multiplayer.is_server():
		pre_step_speed = linear_velocity.length()
		if not armed:
			dud_remaining -= delta
			if dud_remaining <= 0.0:
				queue_free()
				return
		elif exploded:
			smoke_remaining -= delta
			if smoke_remaining <= 0.0:
				queue_free()
				return
		else:
			fuse_remaining -= delta
			if fuse_remaining <= 0.0:
				explode()
				return
		state_timer += delta
		if state_timer >= STATE_SEND_INTERVAL:
			state_timer = 0.0
			sync_state.rpc(global_position, quaternion)
	else:
		var weight := minf(delta * CLIENT_FOLLOW_SPEED, 1.0)
		global_position = global_position.lerp(target_position, weight)
		quaternion = quaternion.slerp(target_rotation, weight)


func _on_body_shape_entered(_body_rid: RID, _body: Node, _body_shape_index: int, _local_shape_index: int) -> void:
	on_impact(maxf(pre_step_speed, linear_velocity.length()))


## Server: the grenade hit something at `speed` m/s.
func on_impact(speed: float) -> void:
	var now := Time.get_ticks_msec()
	if speed < IMPACT_MIN_SPEED or now - last_impact_msec < IMPACT_MIN_INTERVAL_MSEC:
		return
	last_impact_msec = now
	var volume_offset := get_impact_volume_offset(speed)
	play_impact(volume_offset)
	if multiplayer.has_multiplayer_peer():
		play_impact.rpc(volume_offset)


## Softer bounces play quieter: IMPACT_QUIET_DB at IMPACT_MIN_SPEED up to 0 dB at IMPACT_LOUD_SPEED.
static func get_impact_volume_offset(speed: float) -> float:
	var t := inverse_lerp(IMPACT_MIN_SPEED, IMPACT_LOUD_SPEED, speed)
	return lerpf(IMPACT_QUIET_DB, 0.0, clampf(t, 0.0, 1.0))


@rpc("authority", "call_remote", "unreliable")
func play_impact(volume_offset_db: float) -> void:
	if is_finite(volume_offset_db):
		Sounds.play_child(self, &"ImpactAudio", clampf(volume_offset_db, IMPACT_QUIET_DB, 0.0))


func is_smoke() -> bool:
	return definition != null and definition.kind == GrenadeDefinition.Kind.SMOKE


## Server: the fuse ran out. A frag blows up once and the spawner removes it on every peer;
## a smoke grenade starts smoking and is removed when the smoke runs out.
func explode() -> void:
	if exploded or not armed or not multiplayer.is_server():
		return
	exploded = true
	if is_smoke():
		smoke_remaining = definition.smoke_duration
		start_smoke(smoke_remaining)
		if multiplayer.has_multiplayer_peer():
			start_smoke.rpc(smoke_remaining)
		return
	var explosion_service := get_node_or_null("/root/GameRoot/ExplosionService")
	if explosion_service != null:
		explosion_service.call("explode", global_position, definition, owner_peer_id)
	queue_free()


## Every peer: the grenade pops and pours out smoke for `seconds`. Cosmetic, so no cloud on a
## headless server.
@rpc("authority", "call_remote", "reliable")
func start_smoke(seconds: float) -> void:
	exploded = true
	if smoke_cloud != null or definition == null or not is_finite(seconds):
		return
	var fuse_audio := get_node_or_null("FuseAudio") as AudioStreamPlayer3D
	if fuse_audio != null:
		fuse_audio.stop()
	Sounds.play_child(self, &"SmokeAudio")
	var parent := get_parent().get_parent() if get_parent() != null else null
	smoke_cloud = ParticleEffects.spawn_smoke(definition.smoke_scene, parent, global_position, seconds, self)


@rpc("authority", "call_remote", "unreliable_ordered")
func sync_state(server_position: Vector3, server_rotation: Quaternion) -> void:
	target_position = server_position
	target_rotation = server_rotation
