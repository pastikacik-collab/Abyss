class_name GrenadeThrower
extends Node
## Holding and throwing the player's grenades (frag and smoke). The server owns the fuse, the
## throw and the count; the owning client predicts its own state and sends requests.
##
## Flow (grenade slot selected):
## - Equipping a grenade pulls its pin straight away. The lever is still held, so no fuse yet.
## - Hold right click to wind up. Release right click to throw: the longer the hold, the harder
##   the throw (up to the definition's full_charge_time).
## - While winding up, left click lets the lever go: the fuse starts in your hand (cooking).
##   Otherwise the lever flies off as the grenade leaves your hand and the fuse starts then.
## - Switching away puts the pin back, unless the lever is already gone: then the live grenade
##   drops at your feet.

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

## A grenade is in hand with its pin out (set by equipping it).
var pin_pulled: bool = false
var pulled_slot: int = -1
## The kind of grenade in hand.
var pulled_definition: GrenadeDefinition
## Right click is held: winding up the throw.
var winding: bool = false
var wind_start_msec: int = 0
## The lever is gone and the fuse is burning in hand.
var lever_released: bool = false
var fuse_remaining: float = 0.0
var last_throw_msec: int = -100000
var right_button_was_down: bool = false
var hand_visual: MeshInstance3D


func _ready() -> void:
	hotbar.selected_slot_changed.connect(_on_selected_slot_changed)
	hotbar.slots_changed.connect(_on_slots_changed)
	create_hand_visual()
	refresh_held_grenade()


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server():
		return
	if lever_released:
		if not is_owner_active():
			drop_live_grenade()
			return
		fuse_remaining -= delta
		if fuse_remaining <= 0.0:
			explode_in_hand()
	elif winding and not is_owner_active():
		set_hold_state(false, false)


## Called by the player controller for the local player each physics frame (menus closed).
func handle_local_input() -> void:
	var right_down := Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var right_pressed := right_down and not right_button_was_down
	right_button_was_down = right_down
	if not pin_pulled:
		return
	if not winding:
		if right_pressed:
			wind_up()
	elif not right_down:
		throw_grenade()
	elif not lever_released and Input.is_action_just_pressed("fire"):
		release_lever()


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


## How far the current wind-up has charged the throw, 0 to 1.
func get_charge() -> float:
	if not winding or pulled_definition == null:
		return 0.0
	var held_seconds := float(Time.get_ticks_msec() - wind_start_msec) / 1000.0
	return clampf(held_seconds / maxf(pulled_definition.full_charge_time, 0.01), 0.0, 1.0)


## Throw speed for a charge: from min_throw_fraction of throw_speed up to the full throw_speed.
static func get_throw_speed(grenade_definition: GrenadeDefinition, charge: float) -> float:
	var fraction := lerpf(grenade_definition.min_throw_fraction, 1.0, clampf(charge, 0.0, 1.0))
	return grenade_definition.throw_speed * fraction


# --- Local requests (owning peer) -------------------------------------------------------------

func wind_up() -> void:
	if multiplayer.is_server():
		server_wind_up()
		return
	set_hold_state(true, false)
	request_wind_up.rpc_id(1)


func release_lever() -> void:
	if multiplayer.is_server():
		server_release_lever()
		return
	set_hold_state(true, true)
	request_release_lever.rpc_id(1)


func throw_grenade() -> void:
	var yaw: float = player.call("get_effective_aim_yaw")
	var pitch: float = player.call("get_effective_aim_pitch")
	if multiplayer.is_server():
		server_throw(yaw, pitch)
		return
	set_hold_state(false, false)
	request_throw.rpc_id(1, yaw, pitch)


@rpc("any_peer", "call_remote", "reliable")
func request_wind_up() -> void:
	if is_request_from_owner() and not server_wind_up():
		send_hold_state()


@rpc("any_peer", "call_remote", "reliable")
func request_release_lever() -> void:
	if is_request_from_owner() and not server_release_lever():
		send_hold_state()


@rpc("any_peer", "call_remote", "reliable")
func request_throw(client_yaw: float, client_pitch: float) -> void:
	if is_request_from_owner() and not server_throw(client_yaw, client_pitch):
		send_hold_state()


func is_request_from_owner() -> bool:
	return multiplayer.is_server() and multiplayer.get_remote_sender_id() == int(player.get("peer_id"))


# --- Server authority ------------------------------------------------------------------------

func server_wind_up() -> bool:
	if not multiplayer.is_server() or not pin_pulled or winding or pulled_definition == null:
		return false
	if not is_owner_active() or hotbar.get_slot_count(pulled_slot) <= 0:
		return false
	if Time.get_ticks_msec() - last_throw_msec < int(pulled_definition.throw_cooldown * 1000.0):
		return false
	set_hold_state(true, false)
	return true


## Lets the lever go mid wind-up: the fuse starts burning in hand.
func server_release_lever() -> bool:
	if not multiplayer.is_server() or not winding or lever_released or pulled_definition == null:
		return false
	set_hold_state(true, true)
	fuse_remaining = pulled_definition.fuse_time
	return true


## Throws the grenade in hand, harder the longer it was wound up. If the lever was still held it
## flies off now and the full fuse starts.
func server_throw(client_yaw: float, client_pitch: float) -> bool:
	if not multiplayer.is_server() or not winding or pulled_definition == null:
		return false
	var thrown := pulled_definition
	var charge := get_charge()
	var thrown_fuse := fuse_remaining if lever_released else thrown.fuse_time
	if is_finite(client_yaw) and is_finite(client_pitch):
		player.call("apply_requested_aim", client_yaw, client_pitch)
	var direction := get_throw_direction(
		float(player.call("get_effective_aim_yaw")), float(player.call("get_effective_aim_pitch"))
	)
	var origin := get_hand_position() + direction * THROW_FORWARD_OFFSET
	var velocity := direction * get_throw_speed(thrown, charge) + Vector3.UP * thrown.throw_lift
	use_held_grenade()
	last_throw_msec = Time.get_ticks_msec()
	spawn_live_grenade(origin, velocity, thrown_fuse, thrown)
	return true


## The fuse ran out while held. A smoke grenade just drops and starts smoking.
func explode_in_hand() -> void:
	var center := get_hand_position()
	var held := pulled_definition
	use_held_grenade()
	if held == null:
		return
	if held.kind == GrenadeDefinition.Kind.SMOKE:
		spawn_live_grenade(center, Vector3.ZERO, 0.0, held)
		return
	var explosion_service := get_node_or_null("/root/GameRoot/ExplosionService")
	if explosion_service != null:
		explosion_service.call("explode", center, held, int(player.get("peer_id")))


## The cooking grenade leaves the hand without a throw (holder went down or switched away):
## it falls at their feet and keeps burning.
func drop_live_grenade() -> void:
	var remaining := fuse_remaining
	var held := pulled_definition
	var slot := pulled_slot
	use_held_grenade(slot)
	spawn_live_grenade(player.global_position + Vector3.UP * 0.3, Vector3.ZERO, remaining, held)


## Takes the grenade in hand out of its slot and clears the wind-up and fuse. If more are left
## in the selected slot, the next one comes up with its pin out.
func use_held_grenade(slot: int = -1) -> void:
	var used_slot := slot if slot >= 0 else pulled_slot
	var item_id := pulled_definition.item_id if pulled_definition != null else ""
	set_hold_state(false, false)
	if not item_id.is_empty() and hotbar.get_slot_item(used_slot) == item_id:
		hotbar.consume_from_slot(used_slot)
		broadcast_slot(used_slot)
	refresh_held_grenade()
	send_hold_state()


func set_hold_state(is_winding: bool, is_lever_released: bool) -> void:
	if is_winding and not winding:
		wind_start_msec = Time.get_ticks_msec()
	winding = is_winding
	lever_released = is_lever_released
	if not lever_released:
		fuse_remaining = 0.0


func spawn_live_grenade(origin: Vector3, velocity: Vector3, fuse: float, grenade_definition: GrenadeDefinition) -> void:
	var director := get_node_or_null("/root/GameRoot/World/Grenades")
	if director != null and grenade_definition != null:
		director.call("spawn_grenade", int(player.get("peer_id")), origin, velocity, fuse, grenade_definition, player)


## Server: refill grenades (respawn).
func reset_grenades() -> void:
	set_hold_state(false, false)
	var filled := give_starting_grenades()
	if multiplayer.is_server():
		for slot in filled:
			broadcast_slot(slot)
	refresh_held_grenade()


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


## Server: tells the owning client its real wind-up and lever state (after a rejected request
## or a throw), so its prediction can't drift.
func send_hold_state() -> void:
	if not multiplayer.is_server() or not multiplayer.has_multiplayer_peer():
		return
	var owner_peer := int(player.get("peer_id"))
	if owner_peer != multiplayer.get_unique_id() and multiplayer.get_peers().has(owner_peer):
		sync_hold_state.rpc_id(owner_peer, winding, lever_released)


@rpc("authority", "call_remote", "reliable")
func sync_hold_state(server_winding: bool, server_lever_released: bool) -> void:
	set_hold_state(server_winding, server_lever_released)


## Equipping a grenade pulls its pin; anything else puts the pin back. Runs on every peer from
## the hotbar, so the server and the owner agree without an extra message.
func refresh_held_grenade() -> void:
	var selected := get_selected_definition()
	var has_grenade := selected != null and hotbar.get_selected_count() > 0
	pin_pulled = has_grenade
	pulled_slot = hotbar.selected_slot if has_grenade else -1
	pulled_definition = selected if has_grenade else null
	if not has_grenade:
		set_hold_state(false, false)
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
	hand_visual.mesh = pulled_definition.hand_mesh if pulled_definition != null else null
	hand_visual.visible = pin_pulled


func _on_selected_slot_changed(index: int) -> void:
	if lever_released and index != pulled_slot:
		if multiplayer.is_server():
			drop_live_grenade()
			return
		set_hold_state(false, false)
	elif winding and index != pulled_slot:
		set_hold_state(false, false)
	refresh_held_grenade()


func _on_slots_changed(_slots: Array[String]) -> void:
	if not lever_released:
		refresh_held_grenade()
