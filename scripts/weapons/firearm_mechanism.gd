class_name FirearmMechanism
extends RefCounted
## A gun's ammo and timing rules: chamber, magazine, cadence, manual cycling and timed reloads.
## The server runs one to decide what really happens; the owning client runs another to predict
## it. Both use this same code, so prediction and authority can't drift apart.
##
## Rounds are ammo item ids ("ammo_556"), so a magazine can hold mixed ammo and its state saves
## straight into the inventory item.

enum Phase { IDLE, RELOADING, CYCLING }

## Round id used when a gun has no ammo item (tests, prototypes).
const DEFAULT_ROUND := "round"

var definition: WeaponDefinition
## The round that fires next; "" = empty chamber.
var chamber: String = ""
## Rounds in the magazine or tube; the last entry feeds first.
var magazine: Array[String] = []
var phase: Phase = Phase.IDLE
var phase_end_msec: int = 0
var last_shot_msec: int = -1


func _init(weapon_definition: WeaponDefinition = null) -> void:
	definition = weapon_definition


func get_ammo_id() -> String:
	if definition == null or definition.ammo_item_id.is_empty():
		return DEFAULT_ROUND
	return definition.ammo_item_id


## A new gun: a round chambered and the magazine full behind it.
func fill() -> void:
	magazine.clear()
	chamber = ""
	phase = Phase.IDLE
	if definition == null:
		return
	for _index in range(definition.magazine_capacity):
		magazine.append(get_ammo_id())
	chamber = magazine.pop_back()


func get_round_count() -> int:
	return magazine.size() + (1 if not chamber.is_empty() else 0)


func get_magazine_count() -> int:
	return magazine.size()


func is_reloading() -> bool:
	return phase == Phase.RELOADING


# --- Firing ------------------------------------------------------------------------------------

## early_tolerance_msec: how much sooner than the fire-rate interval a shot may come. The server
## uses it for shots a client sent, which arrive with network jitter; see fire().
func can_fire(now_msec: int, early_tolerance_msec: int = 0) -> bool:
	if definition == null or chamber.is_empty() or phase == Phase.CYCLING:
		return false
	# A magazine change can't be interrupted; loading single rounds can.
	if phase == Phase.RELOADING and definition.feed == WeaponDefinition.Feed.MAGAZINE:
		return false
	return (
		last_shot_msec < 0
		or float(now_msec - last_shot_msec) >= definition.get_shot_interval_msec() - float(early_tolerance_msec)
	)


## Fires the chambered round. Returns its ammo id, or "" if the gun can't fire now.
## With an early tolerance, a shot that comes early is booked at the time it was due, not when it
## arrived, so jitter is forgiven but the gun never fires faster than its rate over time.
## late_credit_msec: shots held up on the way (a lost packet sent again) arrive in a bunch. A shot is
## booked up to this much before it arrived, though never before it was due, so the ones behind it
## still count and the rate over time stays the same.
func fire(now_msec: int, early_tolerance_msec: int = 0, late_credit_msec: int = 0) -> String:
	if not can_fire(now_msec, early_tolerance_msec):
		return ""
	if phase == Phase.RELOADING:
		phase = Phase.IDLE
	var fired := chamber
	chamber = ""
	var booked_msec := now_msec - late_credit_msec
	if last_shot_msec >= 0:
		booked_msec = maxi(booked_msec, last_shot_msec + get_shot_spacing_msec())
	last_shot_msec = maxi(booked_msec, 0) if early_tolerance_msec > 0 else now_msec
	if definition.action == WeaponDefinition.Action.MANUAL:
		phase = Phase.CYCLING
		phase_end_msec = now_msec + seconds_to_msec(definition.cycle_time)
	else:
		chamber_next_round()
	return fired


## Time between two shots at best: the fire rate, or working the action when that takes longer.
func get_shot_spacing_msec() -> int:
	var spacing := roundi(definition.get_shot_interval_msec())
	if definition.action == WeaponDefinition.Action.MANUAL:
		spacing = maxi(spacing, seconds_to_msec(definition.cycle_time))
	return spacing


## Server, before a client's shot: finishes working the action if it is done counting from when the
## last shot was booked (see fire), rather than from when it arrived.
func finish_booked_cycle(now_msec: int, early_tolerance_msec: int) -> void:
	if phase == Phase.CYCLING and now_msec + early_tolerance_msec >= last_shot_msec + get_shot_spacing_msec():
		phase = Phase.IDLE
		chamber_next_round()


func chamber_next_round() -> void:
	if chamber.is_empty() and not magazine.is_empty():
		chamber = magazine.pop_back()


# --- Reloading ---------------------------------------------------------------------------------

## Whether a reload could start now with `reserve` rounds available in the inventory.
func can_reload(reserve: int) -> bool:
	return (
		definition != null
		and phase == Phase.IDLE
		and reserve > 0
		and magazine.size() < definition.magazine_capacity
	)


func start_reload(now_msec: int, reserve: int) -> bool:
	if not can_reload(reserve):
		return false
	phase = Phase.RELOADING
	phase_end_msec = now_msec + get_reload_step_msec()
	return true


func get_reload_step_msec() -> int:
	if definition.feed == WeaponDefinition.Feed.INTERNAL:
		return seconds_to_msec(definition.per_round_reload_time)
	return seconds_to_msec(definition.reload_time)


## Stops a reload (weapon put away). Single rounds already loaded stay loaded.
func cancel_reload() -> bool:
	if phase != Phase.RELOADING:
		return false
	phase = Phase.IDLE
	return true


## Finishes whatever timed step is due. `take_rounds` is called with how many rounds are wanted
## and returns how many the inventory gave. Returns true if anything changed.
func update(now_msec: int, take_rounds: Callable) -> bool:
	var changed := false
	while phase != Phase.IDLE and now_msec >= phase_end_msec:
		changed = true
		if phase == Phase.CYCLING:
			phase = Phase.IDLE
			chamber_next_round()
		elif definition.feed == WeaponDefinition.Feed.INTERNAL:
			var loaded := load_rounds(int(take_rounds.call(1)))
			chamber_next_round()
			if loaded > 0 and magazine.size() < definition.magazine_capacity:
				# Next round, timed from when this one finished.
				phase_end_msec += get_reload_step_msec()
			else:
				phase = Phase.IDLE
		else:
			load_rounds(int(take_rounds.call(definition.magazine_capacity - magazine.size())))
			chamber_next_round()
			phase = Phase.IDLE
	return changed


func load_rounds(count: int) -> int:
	var loaded := clampi(count, 0, definition.magazine_capacity - magazine.size())
	for _index in range(loaded):
		magazine.append(get_ammo_id())
	return loaded


# --- State -------------------------------------------------------------------------------------

## What the inventory item keeps: the rounds, not the timers.
func to_item_state() -> Dictionary:
	return {"chamber": chamber, "magazine": magazine.duplicate()}


func load_item_state(state: Dictionary) -> void:
	chamber = String(state.get("chamber", ""))
	magazine.clear()
	for round_id in state.get("magazine", []):
		magazine.append(String(round_id))
	phase = Phase.IDLE


## Full state for correcting the owner's prediction, timers as time remaining.
func to_snapshot(now_msec: int) -> Dictionary:
	var snapshot := to_item_state()
	snapshot["phase"] = phase
	snapshot["phase_remaining_msec"] = maxi(phase_end_msec - now_msec, 0)
	return snapshot


func load_snapshot(snapshot: Dictionary, now_msec: int) -> void:
	load_item_state(snapshot)
	phase = clampi(int(snapshot.get("phase", Phase.IDLE)), Phase.IDLE, Phase.CYCLING) as Phase
	phase_end_msec = now_msec + int(snapshot.get("phase_remaining_msec", 0))


static func seconds_to_msec(seconds: float) -> int:
	return int(round(maxf(seconds, 0.0) * 1000.0))
