class_name BleedingComponent
extends Node
## Server-owned bleeding and blood volume of one player. Each body part has at most one bleed; a
## heavy one replaces a light one. Once a second every bleed takes health off its part through the
## CombatService (so the usual body-part rules and kill credit apply) and drains blood. Losing
## blood doesn't kill; it only washes the colour out of the owner's screen. Only the owner is sent
## the bleeds and blood.

signal bleeding_changed

enum Severity { NONE, LIGHT, HEAVY }

const TICK_SECONDS := 1.0

@export_range(0.0, 20.0, 0.1) var light_damage_per_second: float = 0.5
@export_range(0.0, 20.0, 0.1) var heavy_damage_per_second: float = 2.0
@export_group("Blood")
@export_range(0.5, 10.0, 0.1, "suffix:L") var maximum_blood_liters: float = 5.0
@export_range(0.0, 1.0, 0.005, "suffix:L/s") var light_blood_loss: float = 0.01
@export_range(0.0, 1.0, 0.005, "suffix:L/s") var heavy_blood_loss: float = 0.04
## The screen is fully grey at this much blood or less.
@export_range(0.0, 10.0, 0.1, "suffix:L") var grey_screen_liters: float = 2.5

## Body part -> Severity, only parts that bleed.
var bleeds: Dictionary = {}
## Server: body part -> peer who caused that bleed (0 = nobody).
var attackers: Dictionary = {}
var blood_liters: float = 5.0
var tick_timer: float = 0.0


func _ready() -> void:
	blood_liters = maximum_blood_liters


func _physics_process(delta: float) -> void:
	if bleeds.is_empty() or not multiplayer.is_server():
		return
	tick_timer += delta
	while tick_timer >= TICK_SECONDS and not bleeds.is_empty():
		tick_timer -= TICK_SECONDS
		tick()


func get_health() -> HealthComponent:
	return get_parent().get_node_or_null("Health") as HealthComponent


func get_severity(part_name: String) -> Severity:
	return bleeds.get(part_name, Severity.NONE) as Severity


## The first body part (head down) with this kind of bleed, or "".
func find_bleed(severity: Severity) -> String:
	for part_name in HealthComponent.BODY_PART_NAMES:
		if bleeds.has(part_name) and get_severity(part_name) == severity:
			return part_name
	return ""


## Server: one hit's chance to open a bleed. A single roll, so a hit never causes both kinds.
func roll_bleed(part_name: String, light_chance: float, heavy_chance: float, attacker_peer_id: int = 0) -> void:
	var roll := randf()
	if roll < heavy_chance:
		start_bleed(part_name, Severity.HEAVY, attacker_peer_id)
	elif roll < heavy_chance + light_chance:
		start_bleed(part_name, Severity.LIGHT, attacker_peer_id)


## Server: opens a bleed, or makes an existing light one heavy. False if nothing changed.
func start_bleed(part_name: String, severity: Severity, attacker_peer_id: int = 0) -> bool:
	var health := get_health()
	if not multiplayer.is_server() or health == null or health.is_finished():
		return false
	if not part_name in HealthComponent.BODY_PART_NAMES or severity <= get_severity(part_name):
		return false
	if bleeds.is_empty():
		tick_timer = 0.0
	bleeds[part_name] = severity
	attackers[part_name] = attacker_peer_id
	publish()
	return true


## Server: stops the first bleed of this kind. False if there is none.
func stop_bleed(severity: Severity) -> bool:
	var part_name := find_bleed(severity)
	if not multiplayer.is_server() or part_name.is_empty():
		return false
	bleeds.erase(part_name)
	attackers.erase(part_name)
	publish()
	return true


## Server: one second of every bleed.
func tick() -> void:
	var health := get_health()
	if health == null or health.is_finished():
		clear_bleeds()
		return
	if health.is_incapacitated:
		return
	var combat_service := get_node_or_null("/root/GameRoot/CombatService") as CombatService
	for part_name: String in bleeds.keys():
		var is_heavy := get_severity(part_name) == Severity.HEAVY
		var blood_loss := heavy_blood_loss if is_heavy else light_blood_loss
		blood_liters = maxf(blood_liters - blood_loss * TICK_SECONDS, 0.0)
		if combat_service != null:
			var damage := heavy_damage_per_second if is_heavy else light_damage_per_second
			combat_service.apply_bleed_damage(
				get_parent() as Node3D, part_name, damage * TICK_SECONDS, int(attackers.get(part_name, 0))
			)
		if health.is_finished():
			clear_bleeds()
			return
	publish()


func clear_bleeds() -> void:
	bleeds.clear()
	attackers.clear()
	tick_timer = 0.0
	publish()


## Server: a fresh body, no bleeds and full of blood.
func reset() -> void:
	blood_liters = maximum_blood_liters
	clear_bleeds()


## 1 = full colour with all blood, down to 0 at grey_screen_liters.
func get_screen_saturation() -> float:
	return clampf(inverse_lerp(grey_screen_liters, maximum_blood_liters, blood_liters), 0.0, 1.0)


func publish() -> void:
	bleeding_changed.emit()
	if not is_inside_tree() or not multiplayer.is_server() or not multiplayer.has_multiplayer_peer():
		return
	var owner_peer := int(get_parent().get("peer_id")) if "peer_id" in get_parent() else 0
	if owner_peer in multiplayer.get_peers():
		sync_bleeding.rpc_id(owner_peer, bleeds, blood_liters)


@rpc("authority", "call_remote", "reliable")
func sync_bleeding(server_bleeds: Dictionary, server_blood_liters: float) -> void:
	if multiplayer.is_server():
		return
	bleeds = server_bleeds.duplicate()
	blood_liters = server_blood_liters
	bleeding_changed.emit()
