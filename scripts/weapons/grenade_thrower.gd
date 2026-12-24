class_name GrenadeThrower
extends Equippable
## A grenade in hand (frag, smoke, ...): the item's equip scene. The EquipmentController keeps one
## per kind, on a quick slot: the grenades themselves lie in the backpack. The server owns the fuse, the throw and the count; the owning client predicts
## its own state and sends requests.
##
## Flow (while this slot is selected):
## - Equipping just puts the grenade in hand; the pin is still in.
## - Pressing right click pulls the pin and starts the wind-up. The lever is still held, so no
##   fuse yet. Release right click to throw: the longer the hold, the harder the throw (up to
##   the definition's full_charge_time).
## - While winding up, left click lets the lever go: the fuse starts in your hand (cooking).
##   Otherwise the lever flies off as the grenade leaves your hand and the fuse starts then.
## - Switching away mid wind-up puts the pin back, unless the lever is already gone: then the
##   live grenade drops at your feet.
##
## Sounds are AudioStreamPlayer3D children of the held scene: EquipAudio and PinAudio.

const HAND_HEIGHT := 1.5
const THROW_FORWARD_OFFSET := 0.5

## The pin is out: right click is held (winding up, maybe cooking).
var pin_pulled: bool = false
## The kind of grenade in hand (this slot is selected and not empty), pin in or out.
var pulled_definition: GrenadeDefinition
## Right click is held: winding up the throw.
var winding: bool = false
var wind_start_msec: int = 0
## The lever is gone and the fuse is burning in hand.
var lever_released: bool = false
var fuse_remaining: float = 0.0
var last_throw_msec: int = -100000


func _ready() -> void:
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


func get_definition() -> GrenadeDefinition:
	return get_item_data() as GrenadeDefinition


func get_slot_count() -> int:
	return equipment.get_count_in(slot_index) if equipment != null and equipment.inventory != null else 0


func on_equipped() -> void:
	refresh_held_grenade()
	if pulled_definition != null:
		Sounds.play_child(self, &"EquipAudio")


## Switching away: the pin goes back in, unless the lever is already gone (the live grenade
## drops at the player's feet).
func on_unequipped() -> void:
	if lever_released and multiplayer.is_server():
		drop_live_grenade()
	set_hold_state(false, false)
	refresh_held_grenade()


func on_removed() -> void:
	set_hold_state(false, false)


func handle_owner_input(input: EquipInput) -> void:
	if pulled_definition == null:
		return
	if not winding:
		if input.secondary_pressed:
			wind_up()
	elif not input.secondary_down:
		throw_grenade()
	elif not lever_released and input.primary_pressed:
		release_lever()


func is_owner_active() -> bool:
	var wielder := get_wielder()
	var state := wielder.get_node_or_null("State") as PlayerState if wielder != null else null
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
	var wielder := get_wielder()
	var yaw: float = wielder.call("get_effective_aim_yaw")
	var pitch: float = wielder.call("get_effective_aim_pitch")
	if multiplayer.is_server():
		server_throw(yaw, pitch)
		return
	set_hold_state(false, false)
	show_hand_action(CharacterPose.HandAction.THROW)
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
	var wielder := get_wielder()
	return (
		multiplayer.is_server()
		and wielder != null
		and multiplayer.get_remote_sender_id() == int(wielder.get("peer_id"))
	)


# --- Server authority ------------------------------------------------------------------------

func server_wind_up() -> bool:
	if not is_inside_tree() or not multiplayer.is_server() or winding or pulled_definition == null:
		return false
	if not is_owner_active() or get_slot_count() <= 0:
		return false
	if equipment != null and not equipment.is_switch_done(-1, EquipmentController.SWITCH_SERVER_GRACE_MSEC):
		return false
	if Time.get_ticks_msec() - last_throw_msec < int(pulled_definition.throw_cooldown * 1000.0):
		return false
	set_hold_state(true, false)
	send_pin_sound()
	return true


## Lets the lever go mid wind-up: the fuse starts burning in hand.
func server_release_lever() -> bool:
	if not is_inside_tree() or not multiplayer.is_server() or not winding or lever_released or pulled_definition == null:
		return false
	set_hold_state(true, true)
	fuse_remaining = pulled_definition.fuse_time
	return true


## Throws the grenade in hand, harder the longer it was wound up. If the lever was still held it
## flies off now and the full fuse starts.
func server_throw(client_yaw: float, client_pitch: float) -> bool:
	if not is_inside_tree() or not multiplayer.is_server() or not winding or pulled_definition == null:
		return false
	var wielder := get_wielder()
	var thrown := pulled_definition
	var charge := get_charge()
	var thrown_fuse := fuse_remaining if lever_released else thrown.fuse_time
	if is_finite(client_yaw) and is_finite(client_pitch):
		wielder.call("apply_requested_aim", client_yaw, client_pitch)
	var direction := get_throw_direction(
		float(wielder.call("get_effective_aim_yaw")), float(wielder.call("get_effective_aim_pitch"))
	)
	var origin := get_hand_position() + direction * THROW_FORWARD_OFFSET
	var velocity := direction * get_throw_speed(thrown, charge) + Vector3.UP * thrown.throw_lift
	use_held_grenade()
	show_hand_action(CharacterPose.HandAction.THROW)
	last_throw_msec = Time.get_ticks_msec()
	spawn_live_grenade(origin, velocity, thrown_fuse, thrown)
	return true


## The fuse ran out while held. A smoke grenade just drops and starts smoking.
func explode_in_hand() -> void:
	var center := get_hand_position()
	var held := pulled_definition
	var owner_peer := int(get_wielder().get("peer_id"))
	use_held_grenade()
	if held == null:
		return
	if held.kind == GrenadeDefinition.Kind.SMOKE:
		spawn_live_grenade(center, Vector3.ZERO, 0.0, held)
		return
	var explosion_service := find_game_node("/root/GameRoot/ExplosionService")
	if explosion_service != null:
		explosion_service.call("explode", center, held, owner_peer)


## The cooking grenade leaves the hand without a throw (holder went down or switched away):
## it falls at their feet and keeps burning.
func drop_live_grenade() -> void:
	var remaining := fuse_remaining
	var held := pulled_definition
	var feet := get_wielder().global_position + Vector3.UP * 0.3
	use_held_grenade()
	spawn_live_grenade(feet, Vector3.ZERO, remaining, held)


## Takes the grenade in hand out of the backpack and clears the wind-up and fuse. If more are left,
## the next one comes up with its pin in.
func use_held_grenade() -> void:
	set_hold_state(false, false)
	if equipment != null:
		equipment.consume_from_slot(slot_index)
	refresh_held_grenade()
	send_hold_state()


## Winding up is what pulls the pin, so the pin is out exactly while winding (or cooking).
func set_hold_state(is_winding: bool, is_lever_released: bool) -> void:
	if is_winding and not winding:
		wind_start_msec = Time.get_ticks_msec()
		Sounds.play_child(self, &"PinAudio")
	if is_winding != winding:
		show_hand_action(CharacterPose.HandAction.WIND_UP if is_winding else CharacterPose.HandAction.LOWER)
	winding = is_winding
	pin_pulled = is_winding
	lever_released = is_lever_released
	if not lever_released:
		fuse_remaining = 0.0


## The wielder's arms act it out on every peer. No player (tests): nothing to show.
func show_hand_action(action: CharacterPose.HandAction) -> void:
	var wielder := get_wielder()
	if wielder != null and wielder.has_method("show_hand_action"):
		wielder.call("show_hand_action", action)


func spawn_live_grenade(origin: Vector3, velocity: Vector3, fuse: float, grenade_definition: GrenadeDefinition) -> void:
	var director := find_game_node("/root/GameRoot/World/Grenades")
	var wielder := get_wielder()
	if director != null and grenade_definition != null and wielder != null:
		director.call("spawn_grenade", int(wielder.get("peer_id")), origin, velocity, fuse, grenade_definition, wielder)


## Server: tells the owning client its real wind-up and lever state (after a rejected request
## or a throw), so its prediction can't drift.
func send_hold_state() -> void:
	if not is_inside_tree() or not multiplayer.is_server() or not multiplayer.has_multiplayer_peer():
		return
	var owner_peer := int(get_wielder().get("peer_id"))
	if owner_peer != multiplayer.get_unique_id() and multiplayer.get_peers().has(owner_peer):
		sync_hold_state.rpc_id(owner_peer, winding, lever_released)


## Server: everyone but the owner (who already heard it on their own wind-up) hears the pin.
func send_pin_sound() -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	var owner_peer := int(get_wielder().get("peer_id"))
	for peer in multiplayer.get_peers():
		if peer != owner_peer:
			play_pin_sound.rpc_id(peer)


@rpc("authority", "call_remote", "reliable")
func play_pin_sound() -> void:
	Sounds.play_child(self, &"PinAudio")


@rpc("authority", "call_remote", "reliable")
func sync_hold_state(server_winding: bool, server_lever_released: bool) -> void:
	set_hold_state(server_winding, server_lever_released)


## A grenade is in hand while this slot is selected and has one left. Its pin stays in until
## right click pulls it.
func refresh_held_grenade() -> void:
	var has_grenade := is_active and get_slot_count() > 0 and get_definition() != null
	pulled_definition = get_definition() if has_grenade else null
	if not has_grenade:
		set_hold_state(false, false)


## Looks up a game node through the player, which stays in the tree even when using the last
## grenade has just removed this node (its slot emptied).
func find_game_node(path: NodePath) -> Node:
	var wielder := get_wielder()
	var anchor: Node = (wielder as Node) if wielder != null and wielder.is_inside_tree() else (self as Node)
	return anchor.get_node_or_null(path) if anchor.is_inside_tree() else null


## A fixed point at upper-chest height. The camera isn't used: on the server it follows
## animation blending and can sit well away from the body.
func get_hand_position() -> Vector3:
	return get_wielder().global_position + Vector3.UP * HAND_HEIGHT


## Yaw turns around +Y (0 = facing -Z); positive pitch looks up.
static func get_throw_direction(yaw: float, pitch: float) -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.RIGHT, pitch).rotated(Vector3.UP, yaw).normalized()
