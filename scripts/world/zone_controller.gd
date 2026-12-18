class_name ZoneController
extends Node
## Server-owned circular zone and periodic outside damage.

const DAMAGE_INTERVAL := 1.0

@onready var players: PlayerRegistry = get_node("../World/Players")
@onready var match_director: MatchDirector = get_node("../MatchDirector")

@export var damage_per_tick := 5.0

var center := Vector3.ZERO
var current_radius := 1000.0
var final_radius := 20.0
var shrink_duration := 1200.0
var start_radius := 1000.0
var elapsed := 0.0
var damage_timer := 0.0


func start_zone(zone_center: Vector3, start_radius_p: float, end_radius: float, duration: float) -> bool:
	if not multiplayer.is_server() or start_radius_p <= 0.0 or end_radius <= 0.0 or duration <= 0.0:
		return false
	center = zone_center
	start_radius = start_radius_p
	current_radius = start_radius
	final_radius = minf(end_radius, start_radius)
	shrink_duration = duration
	elapsed = 0.0
	damage_timer = 0.0
	return true


## Turns the zone off: its radius goes back to the size of the whole map.
func stop_zone() -> void:
	center = Vector3.ZERO
	start_radius = 1000.0
	current_radius = start_radius
	final_radius = start_radius
	elapsed = 0.0
	damage_timer = 0.0


func _process(delta: float) -> void:
	if not multiplayer.is_server():
		return
	elapsed = minf(elapsed + delta, shrink_duration)
	current_radius = lerpf(start_radius, final_radius, minf(elapsed / shrink_duration, 1.0))
	damage_timer += delta
	if damage_timer < DAMAGE_INTERVAL:
		return
	damage_timer = 0.0
	for player in players.get_players():
		var offset: Vector2 = Vector2(player.global_position.x - center.x, player.global_position.z - center.z)
		if offset.length() > current_radius:
			(player.get_node("Health") as HealthComponent).apply_damage(damage_per_tick)
			var state := player.get_node("State") as PlayerState
			if state.status == PlayerState.LifeStatus.ELIMINATED:
				match_director.eliminate_player(state.peer_id)
				players.eliminate_player(state.peer_id)
