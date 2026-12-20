class_name RocketLauncher
extends Equippable
## A single-shot launcher (RPG-7) in hand: the item's equip scene. Left click fires its rocket
## along the aim; the empty launcher stays in hand for SPENT_SECONDS, then it is gone. The server checks and fires;
## the owner just asks. The rocket itself is a Rocket spawned by the GrenadeDirector, and the
## rocket's tuning is the GrenadeDefinition in the item's data.
##
## The held scene shows the rocket in the muzzle (a child named LoadedRocket) until it fires.
## "Spent" is saved in the item's slot state, so an empty launcher stays empty wherever it goes.
## Sounds: EquipAudio (optional) on equipping. The shot and whizz belong to the rocket scene.

## The rocket leaves from eye height, this far ahead, so it clears the shooter.
const EYE_HEIGHT := 1.5
const LAUNCH_FORWARD_OFFSET := 0.9
## The empty launcher stays in hand this long after firing.
const SPENT_SECONDS := 2.0
const SPENT_KEY := "spent"

## Server: fired already; any further request is ignored while the slot empties.
var fired: bool = false


func _ready() -> void:
	refresh_loaded_rocket()


## True once this launcher's rocket is gone (from its slot state, on every peer).
func is_spent() -> bool:
	if fired:
		return true
	if equipment == null or equipment.inventory == null:
		return false
	return bool(equipment.inventory.get_slot_state(slot_index).get(SPENT_KEY, false))


func refresh_loaded_rocket() -> void:
	var loaded := get_node_or_null("Model/LoadedRocket") as Node3D
	if loaded != null:
		loaded.visible = not is_spent()


func on_state_replaced() -> void:
	refresh_loaded_rocket()


func get_definition() -> GrenadeDefinition:
	return get_item_data() as GrenadeDefinition


## Right click uses the rifle aim pose and zoom; the rocket leaves along the view either way.
func supports_ads() -> bool:
	return true


func handle_owner_input(input: EquipInput) -> void:
	if input.primary_pressed and not is_spent():
		fire()


func is_owner_active() -> bool:
	var wielder := get_wielder()
	var state := wielder.get_node_or_null("State") as PlayerState if wielder != null else null
	return state != null and state.is_active()


func fire() -> void:
	var wielder := get_wielder()
	if wielder == null:
		return
	var yaw: float = wielder.call("get_effective_aim_yaw")
	var pitch: float = wielder.call("get_effective_aim_pitch")
	if multiplayer.is_server():
		server_fire(yaw, pitch)
	else:
		request_fire.rpc_id(1, yaw, pitch)


@rpc("any_peer", "call_remote", "reliable")
func request_fire(client_yaw: float, client_pitch: float) -> void:
	var wielder := get_wielder()
	if multiplayer.is_server() and wielder != null and multiplayer.get_remote_sender_id() == int(wielder.get("peer_id")):
		server_fire(client_yaw, client_pitch)


## Server: launches the rocket and uses up the launcher. False when it can't fire now.
func server_fire(client_yaw: float, client_pitch: float) -> bool:
	if not is_inside_tree() or not multiplayer.is_server() or is_spent() or not is_active:
		return false
	var definition := get_definition()
	var wielder := get_wielder()
	if definition == null or wielder == null or not is_owner_active():
		return false
	if equipment != null and equipment.inventory.get_slot_count(slot_index) <= 0:
		return false
	if equipment != null and not equipment.is_switch_done(-1, EquipmentController.SWITCH_SERVER_GRACE_MSEC):
		return false
	if is_finite(client_yaw) and is_finite(client_pitch):
		wielder.call("apply_requested_aim", client_yaw, client_pitch)
	var direction := GrenadeThrower.get_throw_direction(
		float(wielder.call("get_effective_aim_yaw")), float(wielder.call("get_effective_aim_pitch"))
	)
	var origin := wielder.global_position + Vector3.UP * EYE_HEIGHT + direction * LAUNCH_FORWARD_OFFSET
	var director := wielder.get_node_or_null("/root/GameRoot/World/Grenades")
	if director == null:
		return false
	var rocket: Node = director.call(
		"spawn_grenade", int(wielder.get("peer_id")), origin, direction * definition.rocket_speed,
		definition.fuse_time, definition, wielder
	)
	if rocket == null:
		return false
	fired = true
	var spent_instance_id := 0
	if equipment != null:
		var inventory := equipment.inventory
		spent_instance_id = inventory.get_slot_instance_id(slot_index)
		inventory.replace_slot_state(slot_index, {SPENT_KEY: true})
		inventory.flush_sync()
	refresh_loaded_rocket()
	# One use: the empty launcher goes a little later, wherever the player has put it by then.
	# Weak: the player may be gone (left, died and despawned) before the timer runs out.
	var equipment_ref: WeakRef = weakref(equipment)
	get_tree().create_timer(SPENT_SECONDS).timeout.connect(
		func() -> void: remove_spent_launcher(equipment_ref.get_ref(), spent_instance_id)
	)
	return true


## Server: takes the empty launcher out of the hotbar or the backpack. Nothing to do if it was
## dropped on the ground or its owner is gone.
static func remove_spent_launcher(found_equipment: Variant, instance_id: int) -> void:
	if not is_instance_valid(found_equipment) or instance_id == 0:
		return
	var owner_equipment := found_equipment as EquipmentController
	if owner_equipment == null or owner_equipment.inventory == null:
		return
	var inventory := owner_equipment.inventory
	var slot := inventory.find_instance(instance_id)
	if slot >= 0:
		inventory.clear_slot(slot)
	elif owner_equipment.backpack != null:
		owner_equipment.backpack.remove_item(instance_id)
	owner_equipment.flush_carried()
	owner_equipment.refresh()


func on_equipped() -> void:
	Sounds.play_child(self, &"EquipAudio")
