class_name StaminaComponent
extends Node
## Server-owned stamina of one player. Sprinting drains it; after a short rest it fills up again.
## Run dry and the player is out of breath: no sprinting until it is back to recover_fraction (full).
## Only the owner is sent it, for the HUD.

signal stamina_changed(current: float, maximum: float, is_exhausted: bool)

## Seconds between updates sent to the owner while it changes.
const SEND_INTERVAL := 0.1

@export var maximum_stamina: float = 100.0
## A full bar lasts maximum_stamina / sprint_drain_per_second seconds of sprinting (4 s).
@export var sprint_drain_per_second: float = 25.0
## An empty bar fills in maximum_stamina / regen_per_second seconds (4 s), after regen_delay.
@export var regen_per_second: float = 25.0
@export var regen_delay: float = 1.0
## Out of breath, sprinting comes back once stamina is up to this share of the maximum.
@export_range(0.0, 1.0, 0.05) var recover_fraction: float = 1.0

var current_stamina: float = 100.0
var is_exhausted: bool = false
## Server: seconds before it starts to fill again.
var regen_wait: float = 0.0
var send_timer: float = 0.0
var unsent := false


func _ready() -> void:
	current_stamina = maximum_stamina


func can_sprint() -> bool:
	return not is_exhausted and current_stamina > 0.0


func get_fraction() -> float:
	return current_stamina / maximum_stamina if maximum_stamina > 0.0 else 0.0


## Server, every physics step: drains while sprinting, otherwise fills after the delay.
func tick(delta: float, is_sprinting: bool) -> void:
	var before := current_stamina
	var was_exhausted := is_exhausted
	if is_sprinting and can_sprint():
		current_stamina = maxf(current_stamina - sprint_drain_per_second * delta, 0.0)
		regen_wait = regen_delay
		if current_stamina <= 0.0:
			is_exhausted = true
	elif regen_wait > 0.0:
		regen_wait = maxf(regen_wait - delta, 0.0)
	else:
		current_stamina = minf(current_stamina + regen_per_second * delta, maximum_stamina)
	if is_exhausted and current_stamina >= maximum_stamina * recover_fraction:
		is_exhausted = false
	if current_stamina != before or is_exhausted != was_exhausted:
		unsent = true
		stamina_changed.emit(current_stamina, maximum_stamina, is_exhausted)
	send_timer = maxf(send_timer - delta, 0.0)
	# A full bar, or catching or losing breath, goes out at once so the HUD shows it.
	if unsent and (send_timer <= 0.0 or is_exhausted != was_exhausted or current_stamina >= maximum_stamina):
		publish()


## Server: a fresh, full bar (respawn).
func reset() -> void:
	current_stamina = maximum_stamina
	is_exhausted = false
	regen_wait = 0.0
	stamina_changed.emit(current_stamina, maximum_stamina, is_exhausted)
	publish()


func publish() -> void:
	unsent = false
	send_timer = SEND_INTERVAL
	if not multiplayer.is_server():
		return
	var owner_peer := int(get_parent().get("peer_id")) if "peer_id" in get_parent() else 0
	if owner_peer != multiplayer.get_unique_id() and owner_peer in multiplayer.get_peers():
		sync_stamina.rpc_id(owner_peer, current_stamina, is_exhausted)


@rpc("authority", "call_remote", "reliable")
func sync_stamina(server_stamina: float, server_exhausted: bool) -> void:
	if not is_finite(server_stamina):
		return
	current_stamina = clampf(server_stamina, 0.0, maximum_stamina)
	is_exhausted = server_exhausted
	stamina_changed.emit(current_stamina, maximum_stamina, is_exhausted)
