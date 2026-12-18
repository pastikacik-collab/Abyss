class_name GrenadeThrower
extends Node
## Pin, cook and throw for the player's grenade slot. The server owns the fuse and the count;
## the owning client predicts the pin state and sends requests.
##
## Controls (grenade slot selected): hold left click = pull pin (fuse starts),
## release = throw, right click while held = put the pin back.

const HAND_HEIGHT := 1.5
const THROW_FORWARD_OFFSET := 0.5
const HAND_VISUAL_OFFSET := Vector3(0.0, 0.0, -0.1)
const HAND_VISUAL_RADIUS := 0.07
const HAND_VISUAL_COLOR := Color(0.15, 0.75, 0.2, 1.0)

@export var definition: GrenadeDefinition = preload("res://resources/weapons/frag_grenade.tres")

@onready var player: CharacterBody3D = get_parent() as CharacterBody3D
@onready var hotbar: HotbarComponent = get_parent().get_node("Hotbar") as HotbarComponent

var pin_pulled: bool = false
var pulled_slot: int = -1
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
	if not pin_pulled:
		if Input.is_action_just_pressed("fire"):
			pull_pin()
	elif right_pressed:
		cancel_throw()
	elif not Input.is_action_pressed("fire"):
		throw_grenade()


func is_grenade_selected() -> bool:
	return hotbar.get_selected_item() == ItemCatalog.GRENADE_FRAG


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
	if not multiplayer.is_server() or pin_pulled or definition == null:
		return false
	if not is_owner_active() or not is_grenade_selected() or hotbar.get_selected_count() <= 0:
		return false
	if Time.get_ticks_msec() - last_throw_msec < int(definition.throw_cooldown * 1000.0):
		return false
	pin_pulled = true
	pulled_slot = hotbar.selected_slot
	fuse_remaining = definition.fuse_time
	update_hand_visual()
	return true


func server_throw(client_yaw: float, client_pitch: float) -> bool:
	if not multiplayer.is_server() or not pin_pulled:
		return false
	if is_finite(client_yaw) and is_finite(client_pitch):
		player.call("apply_requested_aim", client_yaw, client_pitch)
	var direction := get_throw_direction(
		float(player.call("get_effective_aim_yaw")), float(player.call("get_effective_aim_pitch"))
	)
	var origin := get_hand_position() + direction * THROW_FORWARD_OFFSET
	var velocity := direction * definition.throw_speed + Vector3.UP * definition.throw_lift
	var thrown_fuse := fuse_remaining
	finish_pull(true)
	last_throw_msec = Time.get_ticks_msec()
	spawn_live_grenade(origin, velocity, thrown_fuse)
	return true


func server_cancel() -> void:
	if multiplayer.is_server() and pin_pulled:
		finish_pull(false)


## The fuse ran out while held.
func explode_in_hand() -> void:
	var center := get_hand_position()
	finish_pull(true)
	var explosion_service := get_node_or_null("/root/GameRoot/ExplosionService")
	if explosion_service != null:
		explosion_service.call("explode", center, definition, int(player.get("peer_id")))


## The holder went down with the pin out: the grenade falls at their feet and keeps cooking.
func drop_live_grenade() -> void:
	var remaining := fuse_remaining
	finish_pull(true)
	spawn_live_grenade(player.global_position + Vector3.UP * 0.3, Vector3.ZERO, remaining)


## Ends a pull. `used` takes the grenade out of the slot.
func finish_pull(used: bool) -> void:
	var slot := pulled_slot
	pin_pulled = false
	pulled_slot = -1
	fuse_remaining = 0.0
	if used and hotbar.get_slot_item(slot) == ItemCatalog.GRENADE_FRAG:
		hotbar.consume_from_slot(slot)
		broadcast_slot(slot)
	update_hand_visual()
	var owner_peer := int(player.get("peer_id"))
	if owner_peer != multiplayer.get_unique_id() and multiplayer.get_peers().has(owner_peer):
		sync_pin_state.rpc_id(owner_peer, false)


func spawn_live_grenade(origin: Vector3, velocity: Vector3, fuse: float) -> void:
	var director := get_node_or_null("/root/GameRoot/World/Grenades")
	if director != null:
		director.call("spawn_grenade", int(player.get("peer_id")), origin, velocity, fuse, definition, player)


## Server: refill grenades (respawn).
func reset_grenades() -> void:
	pin_pulled = false
	pulled_slot = -1
	fuse_remaining = 0.0
	var slot := give_starting_grenades()
	if multiplayer.is_server() and slot >= 0:
		broadcast_slot(slot)
	update_hand_visual()


## Puts the starting stack in slot 2 (or the slot that already holds grenades). Returns the slot.
func give_starting_grenades() -> int:
	if definition == null or definition.starting_count <= 0:
		return -1
	var slot := hotbar.slots.find(ItemCatalog.GRENADE_FRAG)
	if slot == -1:
		slot = 1 if hotbar.get_slot_item(1).is_empty() else hotbar.slots.find("")
	if slot == -1:
		return -1
	hotbar.set_slot(slot, ItemCatalog.GRENADE_FRAG, definition.starting_count)
	return slot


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
	var sphere := SphereMesh.new()
	sphere.radius = HAND_VISUAL_RADIUS
	sphere.height = HAND_VISUAL_RADIUS * 2.0
	var material := StandardMaterial3D.new()
	material.albedo_color = HAND_VISUAL_COLOR
	sphere.material = material
	hand_visual.mesh = sphere
	hand_visual.position = HAND_VISUAL_OFFSET
	hand.add_child(hand_visual)


func update_hand_visual() -> void:
	if hand_visual != null:
		hand_visual.visible = is_grenade_selected() and (hotbar.get_selected_count() > 0 or pin_pulled)


func _on_selected_slot_changed(index: int) -> void:
	if pin_pulled and index != pulled_slot:
		if multiplayer.is_server():
			server_cancel()
		else:
			pin_pulled = false
			pulled_slot = -1
	update_hand_visual()


func _on_slots_changed(_slots: Array[String]) -> void:
	update_hand_visual()
