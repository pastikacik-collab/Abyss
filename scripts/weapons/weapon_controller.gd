class_name WeaponController
extends Node3D
## Server-owned weapon state, including the loaded magazine and chambered round.

@export var definition: WeaponDefinition

var loaded_magazine: WeaponMagazine
var reserve_magazines: Array[WeaponMagazine] = []
var chambered_round: BulletInstance
var last_fire_time_msec := -1
var loadout_initialized := false
var client_ammo_known := false
var client_chambered_round := false
var client_magazine_rounds := 0
var client_reserve_magazines: Array[int] = []
var last_client_fire_time_msec := -1
var shot_audio_random := RandomNumberGenerator.new()

@onready var shot_audio: AudioStreamPlayer3D = get_node_or_null("ShotAudio") as AudioStreamPlayer3D
@onready var reload_audio: AudioStreamPlayer3D = get_node_or_null("ReloadAudio") as AudioStreamPlayer3D


func _ready() -> void:
	shot_audio_random.randomize()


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


func is_automatic() -> bool:
	return definition != null and definition.fire_mode == WeaponDefinition.FireMode.AUTOMATIC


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


func play_predicted_shot_sound() -> void:
	play_local_shot_sound()


func broadcast_shot_sound(owner_peer_id: int) -> void:
	play_local_shot_sound()
	play_shot_sound_for_peers.rpc(owner_peer_id)


@rpc("authority", "call_remote", "unreliable")
func play_shot_sound_for_peers(owner_peer_id: int) -> void:
	if owner_peer_id != multiplayer.get_unique_id():
		play_local_shot_sound()


func play_predicted_reload_sound() -> void:
	play_local_reload_sound()


func broadcast_reload_sound(owner_peer_id: int) -> void:
	play_local_reload_sound()
	play_reload_sound_for_peers.rpc(owner_peer_id)


@rpc("authority", "call_remote", "unreliable")
func play_reload_sound_for_peers(owner_peer_id: int) -> void:
	if owner_peer_id != multiplayer.get_unique_id():
		play_local_reload_sound()


func play_local_shot_sound() -> void:
	if is_instance_valid(shot_audio) and DisplayServer.get_name() != "headless" and shot_audio.stream != null:
		shot_audio.pitch_scale = shot_audio_random.randf_range(0.96, 1.04)
		shot_audio.volume_db = shot_audio_random.randf_range(-1.2, 1.2)
		shot_audio.play()


func play_local_reload_sound() -> void:
	if is_instance_valid(reload_audio) and DisplayServer.get_name() != "headless" and reload_audio.stream != null:
		reload_audio.play()


func get_ammo_snapshot() -> Dictionary:
	var reserve_counts: Array[int] = []
	for magazine in reserve_magazines:
		reserve_counts.append(magazine.get_round_count())
	return {
		"chambered": chambered_round != null,
		"magazine_rounds": loaded_magazine.get_round_count() if loaded_magazine != null else 0,
		"reserve_magazine_rounds": reserve_counts
	}


func initialize_client_ammo_prediction() -> bool:
	if client_ammo_known or definition == null or definition.bullet == null:
		return false
	client_chambered_round = definition.magazine_capacity > 0
	client_magazine_rounds = maxi(definition.magazine_capacity - 1, 0)
	client_reserve_magazines.clear()
	for index in range(definition.starting_reserve_magazines):
		client_reserve_magazines.append(definition.magazine_capacity)
	client_ammo_known = true
	return true


func can_client_fire(now_msec: int = -1) -> bool:
	if not client_ammo_known:
		initialize_client_ammo_prediction()
	if not client_ammo_known or not client_chambered_round:
		return false
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	var fire_interval_msec := 60000.0 / maxf(definition.fire_rate_rpm, 1.0)
	return (
		last_client_fire_time_msec < 0
		or float(now_msec - last_client_fire_time_msec) >= fire_interval_msec
	)


func consume_client_round(now_msec: int = -1) -> bool:
	if not can_client_fire(now_msec):
		return false
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	client_chambered_round = false
	if client_magazine_rounds > 0:
		client_magazine_rounds -= 1
		client_chambered_round = true
	last_client_fire_time_msec = now_msec
	return true


func predict_client_reload() -> bool:
	if not client_ammo_known or client_reserve_magazines.is_empty():
		return false
	var replacement_rounds: int = client_reserve_magazines.pop_front()
	if client_magazine_rounds > 0:
		client_reserve_magazines.append(client_magazine_rounds)
	client_magazine_rounds = replacement_rounds
	if not client_chambered_round and client_magazine_rounds > 0:
		client_magazine_rounds -= 1
		client_chambered_round = true
	return true


func apply_client_ammo_snapshot(snapshot: Dictionary) -> void:
	client_chambered_round = bool(snapshot.get("chambered", false))
	client_magazine_rounds = int(snapshot.get("magazine_rounds", 0))
	client_reserve_magazines.clear()
	for reserve_rounds in snapshot.get("reserve_magazine_rounds", []):
		client_reserve_magazines.append(int(reserve_rounds))
	client_ammo_known = true


func create_filled_magazine() -> WeaponMagazine:
	var magazine := WeaponMagazine.new(definition.magazine_capacity)
	for index in range(definition.magazine_capacity):
		magazine.load_round(definition.bullet)
	return magazine
