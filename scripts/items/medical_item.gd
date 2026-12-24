class_name MedicalItem
extends Equippable
## A bandage-like item in hand (gauze, tourniquet), drawn from the backpack on a quick slot. Left
## click starts using it; after its use time one bleed of the kind it treats stops and one item is
## used up. Right click or switching away cancels and keeps the item. The server owns the timer and
## the result; the owner predicts the start for the progress bar.

var using: bool = false
var use_elapsed: float = 0.0


func _physics_process(delta: float) -> void:
	if not using:
		return
	use_elapsed += delta
	if not multiplayer.is_server():
		return
	if not is_owner_active() or not can_treat():
		stop_using()
	elif use_elapsed >= get_definition().use_seconds:
		finish_use()


func get_definition() -> MedicalDefinition:
	return get_item_data() as MedicalDefinition


func get_bleeding() -> BleedingComponent:
	var wielder := get_wielder()
	return wielder.get_node_or_null("Bleeding") as BleedingComponent if wielder != null else null


func get_slot_count() -> int:
	return equipment.get_count_in(slot_index) if equipment != null and equipment.inventory != null else 0


## Whether the holder has a bleed this item stops.
func can_treat() -> bool:
	var bleeding := get_bleeding()
	return bleeding != null and get_definition() != null and not bleeding.find_bleed(get_definition().treats).is_empty()


func is_owner_active() -> bool:
	var wielder := get_wielder()
	var state := wielder.get_node_or_null("State") as PlayerState if wielder != null else null
	return state != null and state.is_active()


## How far the current use is, 0 to 1.
func get_progress() -> float:
	if not using or get_definition() == null:
		return 0.0
	return clampf(use_elapsed / get_definition().use_seconds, 0.0, 1.0)


func on_unequipped() -> void:
	set_using(false)


func on_removed() -> void:
	set_using(false)


func handle_owner_input(input: EquipInput) -> void:
	if using:
		if input.secondary_pressed:
			cancel_use()
	elif input.primary_pressed and can_treat():
		start_use()


# --- Local requests (owning peer) -------------------------------------------------------------

func start_use() -> void:
	if multiplayer.is_server():
		server_start_use()
		return
	set_using(true)
	request_start_use.rpc_id(1)


func cancel_use() -> void:
	set_using(false)
	if not multiplayer.is_server():
		request_cancel_use.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func request_start_use() -> void:
	if is_request_from_owner() and not server_start_use():
		send_use_state()


@rpc("any_peer", "call_remote", "reliable")
func request_cancel_use() -> void:
	if is_request_from_owner():
		set_using(false)


func is_request_from_owner() -> bool:
	var wielder := get_wielder()
	return (
		multiplayer.is_server()
		and wielder != null
		and multiplayer.get_remote_sender_id() == int(wielder.get("peer_id"))
	)


# --- Server authority ------------------------------------------------------------------------

func server_start_use() -> bool:
	if not is_inside_tree() or not multiplayer.is_server() or using or not is_active:
		return false
	if not is_owner_active() or get_slot_count() <= 0 or not can_treat():
		return false
	if not equipment.is_switch_done(-1, EquipmentController.SWITCH_SERVER_GRACE_MSEC):
		return false
	set_using(true)
	return true


func finish_use() -> void:
	stop_using()
	# Last: using the final one empties the quick slot, which removes this node.
	if get_bleeding().stop_bleed(get_definition().treats):
		equipment.consume_from_slot(slot_index)


func stop_using() -> void:
	set_using(false)
	send_use_state()


func set_using(is_using: bool) -> void:
	var wielder := get_wielder()
	if is_using != using and wielder != null and wielder.has_method("show_hand_action"):
		wielder.call("show_hand_action", CharacterPose.HandAction.START_USE if is_using else CharacterPose.HandAction.STOP_USE)
	using = is_using
	use_elapsed = 0.0


## Server: tells the owning client whether it is really using the item.
func send_use_state() -> void:
	if not is_inside_tree() or not multiplayer.is_server() or not multiplayer.has_multiplayer_peer():
		return
	var owner_peer := int(get_wielder().get("peer_id"))
	if owner_peer in multiplayer.get_peers():
		sync_use_state.rpc_id(owner_peer, using)


@rpc("authority", "call_remote", "reliable")
func sync_use_state(server_using: bool) -> void:
	if server_using != using:
		set_using(server_using)
