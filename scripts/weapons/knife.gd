class_name Knife
extends Equippable
## The knife every player always has, on its own slot (key 4, ItemContainer.KNIFE_SLOT). Left click
## slashes, right click stabs harder but slower. The owner swings at once and asks the server; the
## server checks the cooldown, casts a short ray from the eye and damages the body part it hits,
## with that part's damage multiplier (a head hit counts double). The swing itself is the arm
## moving (CharacterPose.HandAction.SLASH and STAB), shown to every peer.
##
## Scene: Model holds the M9 Bayonet model (CREDITS.md), its handle at the origin and its blade
## along +X, which the hand mount turns to point forward. Model's turn in the scene tilts the blade
## up where its owner sees it; seen by others it goes straight on from the hand.

## No single hit kills: a stab to the head (x2) takes it to exactly 0 (HealthComponent: a vital
## part at 0 survives until the next hit).
@export var slash_damage: float = 17.0
@export var stab_damage: float = 20.0
## Seconds before the next swing.
@export var slash_cooldown: float = 0.45
@export var stab_cooldown: float = 1.0
## How far the blade reaches from the eye, in metres.
@export var reach: float = 1.8

## Ticks (msec) the next swing is allowed at; the server keeps its own.
var next_swing_msec: int = 0
## Server: when this knife may swing again.
var server_next_swing_msec: int = 0
## The Model's turn in the scene, for the first-person view.
var first_person_tilt := Basis.IDENTITY

func _ready() -> void:
	var model := get_node_or_null("Model") as Node3D
	if model != null:
		first_person_tilt = model.basis

func _process(_delta: float) -> void:
	var model := get_node_or_null("Model") as Node3D
	if model != null:
		model.basis = first_person_tilt if is_seen_first_person() else Basis.IDENTITY

## Through its owner's own eyes (CharacterPose.is_first_person).
func is_seen_first_person() -> bool:
	var wielder := get_wielder()
	var body := wielder.get("body") as CharacterRig if wielder != null else null
	return body != null and body.get_pose().is_first_person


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
	show_swing(heavy)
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
	# The one who swung already showed it.
	if int(wielder.get("peer_id")) != multiplayer.get_unique_id():
		show_swing(heavy)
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

## The arm swings here, and from the server for everyone else.
func show_swing(heavy: bool) -> void:
	var wielder := get_wielder()
	if wielder != null and wielder.has_method("show_hand_action"):
		wielder.call("show_hand_action", CharacterPose.HandAction.STAB if heavy else CharacterPose.HandAction.SLASH)
