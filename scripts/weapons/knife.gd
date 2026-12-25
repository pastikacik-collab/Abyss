class_name Knife
extends Equippable
## The knife every player always has, on its own slot (key 4, ItemContainer.KNIFE_SLOT). Left click
## slashes, right click stabs harder but slower. The owner swings at once and asks the server; the
## server checks the cooldown, casts a short ray from the eye and damages the body part it hits,
## with that part's damage multiplier (a head hit counts double), then shows the swing to the
## other peers.
##
## Scene: a child Node3D named Model is what swings; it holds the M9 Bayonet model (CREDITS.md).

@export var slash_damage: float = 35.0
@export var stab_damage: float = 65.0
## Seconds before the next swing.
@export var slash_cooldown: float = 0.45
@export var stab_cooldown: float = 1.0
## How far the blade reaches from the eye, in metres.
@export var reach: float = 1.8

const SWING_SECONDS := 0.18
## Swing rotation of the model (radians): a slash cuts across, a stab thrusts forward.
const SLASH_SWING := Vector3(0.0, 1.1, -0.6)
const STAB_PUSH := Vector3(0.0, 0.0, -0.25)

## Ticks (msec) the next swing is allowed at; the server keeps its own.
var next_swing_msec: int = 0
## Server: when this knife may swing again.
var server_next_swing_msec: int = 0
var swing_tween: Tween


func handle_owner_input(input: EquipInput) -> void:
	if input.primary_pressed:
		swing(false)
	elif input.secondary_pressed:
		swing(true)


func swing(heavy: bool) -> void:
	var wielder := get_wielder()
	if wielder == null or Time.get_ticks_msec() < next_swing_msec:
		return
	next_swing_msec = Time.get_ticks_msec() + roundi(get_cooldown(heavy) * 1000.0)
	play_swing(heavy)
	var yaw: float = wielder.call("get_effective_aim_yaw")
	var pitch: float = wielder.call("get_effective_aim_pitch")
	if multiplayer.is_server():
		server_swing(heavy, yaw, pitch)
	else:
		request_swing.rpc_id(1, heavy, yaw, pitch)


func get_cooldown(heavy: bool) -> float:
	return stab_cooldown if heavy else slash_cooldown


func get_damage(heavy: bool) -> float:
	return stab_damage if heavy else slash_damage


@rpc("any_peer", "call_remote", "reliable")
func request_swing(heavy: bool, client_yaw: float, client_pitch: float) -> void:
	var wielder := get_wielder()
	if multiplayer.is_server() and wielder != null and multiplayer.get_remote_sender_id() == int(wielder.get("peer_id")):
		server_swing(heavy, client_yaw, client_pitch)


## Server: one swing. Returns the collider it damaged, or null (too soon, not in hand, a miss).
func server_swing(heavy: bool, client_yaw: float, client_pitch: float, now_msec: int = -1) -> Object:
	if not is_inside_tree() or not multiplayer.is_server() or not is_active:
		return null
	var wielder := get_wielder()
	var state := wielder.get_node_or_null("State") as PlayerState if wielder != null else null
	if state == null or not state.is_active():
		return null
	if equipment != null and not equipment.is_switch_done(-1, EquipmentController.SWITCH_SERVER_GRACE_MSEC):
		return null
	var now := Time.get_ticks_msec() if now_msec < 0 else now_msec
	# A little slack for the request's travel time.
	if now < server_next_swing_msec - EquipmentController.SWITCH_SERVER_GRACE_MSEC:
		return null
	server_next_swing_msec = now + roundi(get_cooldown(heavy) * 1000.0)
	if is_finite(client_yaw) and is_finite(client_pitch) and wielder.has_method("apply_requested_aim"):
		wielder.call("apply_requested_aim", client_yaw, client_pitch)
	show_swing.rpc(heavy)
	if int(wielder.get("peer_id")) != multiplayer.get_unique_id():
		play_swing(heavy)
	var hit := cast_blade(wielder)
	if hit.is_empty():
		return null
	var combat := get_node_or_null("/root/GameRoot/CombatService") as CombatService
	if combat == null or not combat.apply_hitbox_damage(hit.collider, get_damage(heavy), int(wielder.get("peer_id"))):
		return null
	return hit.collider


## What the blade meets from the eye along the aim: a hitbox or a wall. Empty on a miss.
func cast_blade(wielder: CharacterBody3D) -> Dictionary:
	var origin: Vector3 = wielder.call("get_eye_position") if wielder.has_method("get_eye_position") else wielder.global_position + Vector3.UP * 1.5
	var direction := GrenadeThrower.get_throw_direction(
		float(wielder.call("get_effective_aim_yaw")), float(wielder.call("get_effective_aim_pitch"))
	)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * reach)
	query.collide_with_areas = true
	query.collision_mask = 0xFFFFFFFF & ~GroundLoot.COLLISION_LAYER
	var excluded: Array[RID] = [wielder.get_rid()]
	for node in wielder.find_children("*", "CollisionObject3D", true, false):
		excluded.append((node as CollisionObject3D).get_rid())
	query.exclude = excluded
	return wielder.get_world_3d().direct_space_state.intersect_ray(query)


## Every peer but the one who swung (it already did): the swing, for everyone to see.
@rpc("authority", "call_remote", "reliable")
func show_swing(heavy: bool) -> void:
	var wielder := get_wielder()
	if wielder != null and int(wielder.get("peer_id")) == multiplayer.get_unique_id():
		return
	play_swing(heavy)


func play_swing(heavy: bool) -> void:
	var model := get_node_or_null("Model") as Node3D
	if model == null or not model.is_inside_tree():
		return
	if swing_tween != null and swing_tween.is_valid():
		swing_tween.kill()
	model.rotation = Vector3.ZERO
	model.position = Vector3.ZERO
	swing_tween = create_tween()
	if heavy:
		swing_tween.tween_property(model, "position", STAB_PUSH, SWING_SECONDS * 0.6)
		swing_tween.tween_property(model, "position", Vector3.ZERO, SWING_SECONDS)
	else:
		swing_tween.tween_property(model, "rotation", SLASH_SWING, SWING_SECONDS * 0.5)
		swing_tween.tween_property(model, "rotation", Vector3.ZERO, SWING_SECONDS)


func on_unequipped() -> void:
	if swing_tween != null and swing_tween.is_valid():
		swing_tween.kill()
	var model := get_node_or_null("Model") as Node3D
	if model != null:
		model.rotation = Vector3.ZERO
		model.position = Vector3.ZERO
