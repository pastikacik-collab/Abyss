class_name GrenadeThrower
extends Node
## Pin, cook and throw for the player's grenade slots (frag and smoke). The server owns the fuse and the count;
## the owning client predicts the pin state and sends requests.
##
## Controls (grenade slot selected): right click = pull the pin (the fuse starts; holding on to
## it cooks it) or, with the pin out, put it back. Left click = throw. A grenade thrown with the
## pin still in is a dud: it never goes off, and the grenade is wasted.

const HAND_HEIGHT := 1.5
const THROW_FORWARD_OFFSET := 0.5
const HAND_VISUAL_OFFSET := Vector3(0.0, 0.0, -0.1)

## Every grenade type the player can throw, matched to hotbar items by item_id.
@export var definitions: Array[GrenadeDefinition] = [
	preload("res://resources/weapons/frag_grenade.tres"),
	preload("res://resources/weapons/smoke_grenade.tres"),
]

@onready var player: CharacterBody3D = get_parent() as CharacterBody3D
@onready var hotbar: HotbarComponent = get_parent().get_node("Hotbar") as HotbarComponent

var pin_pulled: bool = false
var pulled_slot: int = -1
## The kind of grenade whose pin is out.
var pulled_definition: GrenadeDefinition
var fuse_remaining: float = 0.0
var last_throw_msec: int = -100000
var right_button_was_down: bool = false
var hand_visual: MeshInstance3D


func _ready() -> void:
	hotbar.selected_slot_changed.connect(_on_selected_slot_changed)
	hotbar.slots_changed.connect(_on_slots_changed)
	create_hand_visual()
	update_hand_visual()


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or not pin_pulled:
		return
	if not is_owner_active():
		drop_live_grenade()
		return
	fuse_remaining -= delta
	if fuse_remaining <= 0.0:
		explode_in_hand()


## Called by the player controller for the local player each physics frame (menus closed).
func handle_local_input() -> void:
	var right_down := Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var right_pressed := right_down and not right_button_was_down
	right_button_was_down = right_down
	if not is_grenade_selected():
		return
	if Input.is_action_just_pressed("fire"):
		throw_grenade()
	elif right_pressed:
		if pin_pulled:
			cancel_throw()
		else:
			pull_pin()


func is_grenade_selected() -> bool:
	return get_selected_definition() != null


func get_selected_definition() -> GrenadeDefinition:
	return get_definition_for_item(hotbar.get_selected_item())


func get_definition_for_item(item_id: String) -> GrenadeDefinition:
	if item_id.is_empty():
		return null
	for grenade_definition in definitions:
		if grenade_definition != null and grenade_definition.item_id == item_id:
			return grenade_definition
	return null


func is_owner_active() -> bool:
	var state := player.get_node_or_null("State") as PlayerState
	return state != null and state.is_active()


# --- Local requests (owning peer) -------------------------------------------------------------

func pull_pin() -> void:
	if multiplayer.is_server():
		server_pull_pin()
		return
	if hotbar.get_selected_count() <= 0:
		return
	pin_pulled = true
	pulled_slot = hotbar.selected_slot
	pulled_definition = get_selected_definition()
	update_hand_visual()
	request_pull_pin.rpc_id(1)


func throw_grenade() -> void:
	var yaw: float = player.call("get_effective_aim_yaw")
	var pitch: float = player.call("get_effective_aim_pitch")
	if multiplayer.is_server():
		server_throw(yaw, pitch)
		return
	pin_pulled = false
	update_hand_visual()
	request_throw.rpc_id(1, yaw, pitch)


func cancel_throw() -> void:
	if multiplayer.is_server():
		server_cancel()
		return
	pin_pulled = false
	update_hand_visual()
	request_cancel.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func request_pull_pin() -> void:
	if not is_request_from_owner():
		return
	if not server_pull_pin():
		sync_pin_state.rpc_id(multiplayer.get_remote_sender_id(), pin_pulled)


@rpc("any_peer", "call_remote", "reliable")
func request_throw(client_yaw: float, client_pitch: float) -> void:
	if not is_request_from_owner():
		return
	if not server_throw(client_yaw, client_pitch):
		sync_pin_state.rpc_id(multiplayer.get_remote_sender_id(), pin_pulled)


@rpc("any_peer", "call_remote", "reliable")
func request_cancel() -> void:
	if is_request_from_owner():
		server_cancel()


func is_request_from_owner() -> bool:
	return multiplayer.is_server() and multiplayer.get_remote_sender_id() == int(player.get("peer_id"))


# --- Server authority ------------------------------------------------------------------------

func server_pull_pin() -> bool:
	var selected := get_selected_definition()
	if not multiplayer.is_server() or pin_pulled or selected == null:
		return false
	if not is_owner_active() or hotbar.get_selected_count() <= 0:
		return false
	if Time.get_ticks_msec() - last_throw_msec < int(selected.throw_cooldown * 1000.0):
		return false
	pin_pulled = true
	pulled_slot = hotbar.selected_slot
	pulled_definition = selected
	fuse_remaining = selected.fuse_time
	update_hand_visual()
	return true


## Server: throws the grenade in hand. With the pin out it is live; with the pin in it is a dud
## that never goes off, and the grenade is used up all the same.
func server_throw(client_yaw: float, client_pitch: float) -> bool:
	if not multiplayer.is_server():
		return false
	var armed := pin_pulled
	var thrown := pulled_definition if armed else get_selected_definition()
	if thrown == null:
		return false
	if not armed:
		if not is_owner_active() or hotbar.get_selected_count() <= 0:
			return false
		if Time.get_ticks_msec() - last_throw_msec < int(thrown.throw_cooldown * 1000.0):
			return false
	if is_finite(client_yaw) and is_finite(client_pitch):
		player.call("apply_requested_aim", client_yaw, client_pitch)
	var direction := get_throw_direction(
		float(player.call("get_effective_aim_yaw")), float(player.call("get_effective_aim_pitch"))
	)
	var origin := get_hand_position() + direction * THROW_FORWARD_OFFSET
	var velocity := direction * thrown.throw_speed + Vector3.UP * thrown.throw_lift
	var thrown_fuse := fuse_remaining
	if armed:
		finish_pull(true)
	else:
		var slot := hotbar.selected_slot
		hotbar.consume_from_slot(slot)
		broadcast_slot(slot)
		update_hand_visual()
	last_throw_msec = Time.get_ticks_msec()
	spawn_live_grenade(origin, velocity, thrown_fuse, thrown, armed)
	return true


func server_cancel() -> void:
	if multiplayer.is_server() and pin_pulled:
		finish_pull(false)


## The fuse ran out while held. A smoke grenade just drops and starts smoking.
func explode_in_hand() -> void:
	var center := get_hand_position()
	var held := pulled_definition
	finish_pull(true)
	if held == null:
		return
	if held.kind == GrenadeDefinition.Kind.SMOKE:
		spawn_live_grenade(center, Vector3.ZERO, 0.0, held)
		return
	var explosion_service := get_node_or_null("/root/GameRoot/ExplosionService")
	if explosion_service != null:
		explosion_service.call("explode", center, held, int(player.get("peer_id")))


## The holder went down with the pin out: the grenade falls at their feet and keeps cooking.
func drop_live_grenade() -> void:
	var remaining := fuse_remaining
	var held := pulled_definition
	finish_pull(true)
	spawn_live_grenade(player.global_position + Vector3.UP * 0.3, Vector3.ZERO, remaining, held)


## Ends a pull. `used` takes the grenade out of the slot.
func finish_pull(used: bool) -> void:
	var slot := pulled_slot
	var item_id := pulled_definition.item_id if pulled_definition != null else ""
	pin_pulled = false
	pulled_slot = -1
	pulled_definition = null
	fuse_remaining = 0.0
	if used and not item_id.is_empty() and hotbar.get_slot_item(slot) == item_id:
		hotbar.consume_from_slot(slot)
		broadcast_slot(slot)
	update_hand_visual()
	var owner_peer := int(player.get("peer_id"))
	if owner_peer != multiplayer.get_unique_id() and multiplayer.get_peers().has(owner_peer):
		sync_pin_state.rpc_id(owner_peer, false)


func spawn_live_grenade(
	origin: Vector3, velocity: Vector3, fuse: float, grenade_definition: GrenadeDefinition, armed: bool = true
) -> void:
	var director := get_node_or_null("/root/GameRoot/World/Grenades")
	if director != null and grenade_definition != null:
		director.call(
			"spawn_grenade", int(player.get("peer_id")), origin, velocity, fuse, grenade_definition, player, armed
		)


## Server: refill grenades (respawn).
func reset_grenades() -> void:
	pin_pulled = false
	pulled_slot = -1
	pulled_definition = null
	fuse_remaining = 0.0
	var filled := give_starting_grenades()
	if multiplayer.is_server():
		for slot in filled:
			broadcast_slot(slot)
	update_hand_visual()


## Puts each grenade type's starting stack in its starting slot (frag: 2, smoke: 3), or in the
## slot that already holds that type, or the first free one. Returns the slots filled.
func give_starting_grenades() -> Array[int]:
	var filled: Array[int] = []
	for grenade_definition in definitions:
		if grenade_definition == null or grenade_definition.starting_count <= 0:
			continue
		var item_id := grenade_definition.item_id
		var slot := hotbar.slots.find(item_id)
		if slot == -1:
			var wanted := grenade_definition.starting_slot
			slot = wanted if hotbar.get_slot_item(wanted).is_empty() else hotbar.slots.find("")
		if slot == -1:
			continue
		hotbar.set_slot(slot, item_id, grenade_definition.starting_count)
		filled.append(slot)
	return filled


func broadcast_slot(slot: int) -> void:
	if multiplayer.is_server() and multiplayer.has_multiplayer_peer():
		sync_slot.rpc(slot, hotbar.get_slot_item(slot), hotbar.get_slot_count(slot))


@rpc("authority", "call_remote", "reliable")
func sync_slot(slot: int, item_id: String, count: int) -> void:
	if item_id.is_empty() or count <= 0:
		hotbar.clear_slot(slot)
	else:
		hotbar.set_slot(slot, item_id, count)


@rpc("authority", "call_remote", "reliable")
func sync_pin_state(server_pin_pulled: bool) -> void:
	pin_pulled = server_pin_pulled
	if not pin_pulled:
		pulled_slot = -1
		pulled_definition = null
	update_hand_visual()


## A fixed point at upper-chest height. The camera isn't used: on the server it follows
## animation blending and can sit well away from the body.
func get_hand_position() -> Vector3:
	return player.global_position + Vector3.UP * HAND_HEIGHT


## Yaw turns around +Y (0 = facing -Z); positive pitch looks up.
static func get_throw_direction(yaw: float, pitch: float) -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.RIGHT, pitch).rotated(Vector3.UP, yaw).normalized()


# --- Visuals ---------------------------------------------------------------------------------

func create_hand_visual() -> void:
	var hand := player.get_node_or_null("Torso/Armature/Skeleton3D/left_hand_bone") as Node3D
	if hand == null:
		return
	hand_visual = MeshInstance3D.new()
	hand_visual.name = "GrenadeInHand"
	hand_visual.position = HAND_VISUAL_OFFSET
	hand.add_child(hand_visual)


func update_hand_visual() -> void:
	if hand_visual == null:
		return
	var shown := pulled_definition if pin_pulled and pulled_definition != null else get_selected_definition()
	hand_visual.mesh = shown.hand_mesh if shown != null else null
	hand_visual.visible = shown != null and (hotbar.get_selected_count() > 0 or pin_pulled)


func _on_selected_slot_changed(index: int) -> void:
	if pin_pulled and index != pulled_slot:
		if multiplayer.is_server():
			server_cancel()
		else:
			pin_pulled = false
			pulled_slot = -1
			pulled_definition = null
	update_hand_visual()


func _on_slots_changed(_slots: Array[String]) -> void:
	update_hand_visual()
