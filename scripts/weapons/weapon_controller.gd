class_name WeaponController
extends Node3D
## Server-owned weapon state, including the loaded magazine and chambered round.

@export var definition: WeaponDefinition

var loaded_magazine: WeaponMagazine
var reserve_magazines: Array[WeaponMagazine] = []
var chambered_round: BulletInstance
var last_fire_time_msec := -1
var loadout_initialized := false


func initialize_starter_loadout() -> bool:
	if not multiplayer.is_server() or loadout_initialized or definition == null or definition.bullet == null:
		return false
	loaded_magazine = create_filled_magazine()
	for index in range(definition.starting_reserve_magazines):
		reserve_magazines.append(create_filled_magazine())
	chambered_round = loaded_magazine.take_round()
	loadout_initialized = true
	return true


func fire(now_msec: int = -1) -> BulletInstance:
	if not multiplayer.is_server() or not loadout_initialized or chambered_round == null:
		return null
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	var fire_interval_msec := 60000.0 / maxf(definition.fire_rate_rpm, 1.0)
	if last_fire_time_msec >= 0 and float(now_msec - last_fire_time_msec) < fire_interval_msec:
		return null

	var fired_round := chambered_round
	chambered_round = loaded_magazine.take_round()
	last_fire_time_msec = now_msec
	return fired_round


func reload() -> bool:
	if not multiplayer.is_server() or not loadout_initialized or reserve_magazines.is_empty():
		return false
	var replacement_magazine: WeaponMagazine = reserve_magazines.pop_front() as WeaponMagazine
	if loaded_magazine != null and loaded_magazine.get_round_count() > 0:
		reserve_magazines.append(loaded_magazine)
	loaded_magazine = replacement_magazine
	if chambered_round == null:
		chambered_round = loaded_magazine.take_round()
	return true


func get_ammo_snapshot() -> Dictionary:
	var reserve_counts: Array[int] = []
	for magazine in reserve_magazines:
		reserve_counts.append(magazine.get_round_count())
	return {
		"chambered": chambered_round != null,
		"magazine_rounds": loaded_magazine.get_round_count() if loaded_magazine != null else 0,
		"reserve_magazine_rounds": reserve_counts
	}


func create_filled_magazine() -> WeaponMagazine:
	var magazine := WeaponMagazine.new(definition.magazine_capacity)
	for index in range(definition.magazine_capacity):
		magazine.load_round(definition.bullet)
	return magazine
