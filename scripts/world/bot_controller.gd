extends CharacterBody3D
## Simple server-driven test bot that follows and attacks the nearest player.

const MOVE_SPEED := 3.0
const ATTACK_DISTANCE := 1.5

@export var bot_id := 0

@onready var players: PlayerRegistry = get_node("/root/GameRoot/World/Players")
@onready var match_director: MatchDirector = get_node("/root/GameRoot/MatchDirector")

var attack_timer := 0.0
var state_timer := 0.0
var target_position := Vector3.ZERO
var target_yaw := 0.0


func _ready() -> void:
	add_to_group("bots")
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#d0d0d0")
	(get_node("Visual") as MeshInstance3D).material_override = material
	var state := get_node("State") as PlayerState
	state.peer_id = -bot_id
	state.team_id = -1
	target_position = global_position


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server():
		global_position = global_position.lerp(target_position, minf(delta * 14.0, 1.0))
		rotation.y = lerp_angle(rotation.y, target_yaw, minf(delta * 14.0, 1.0))
		return
	state_timer += delta
	var target := nearest_player()
	if target == null:
		velocity.x = 0.0
		velocity.z = 0.0
		attack_timer = 0.0
	else:
		var offset: Vector3 = target.global_position - global_position
		offset.y = 0.0
		if offset.length() <= ATTACK_DISTANCE:
			velocity = Vector3.ZERO
			attack_timer += delta
			if attack_timer >= 1.0:
				attack_timer = 0.0
				(target.get_node("Health") as HealthComponent).apply_damage(10.0)
				var state := target.get_node("State") as PlayerState
				if state.status == PlayerState.LifeStatus.ELIMINATED:
					match_director.eliminate_player(state.peer_id)
					players.eliminate_player(state.peer_id)
		else:
			attack_timer = 0.0
			var direction := offset.normalized()
			velocity.x = direction.x * MOVE_SPEED
			velocity.z = direction.z * MOVE_SPEED
			rotation.y = atan2(-direction.x, -direction.z)
			if is_on_floor():
				velocity.y = 0.0
			else:
				velocity.y -= 24.0 * delta
			move_and_slide()
	if state_timer >= 0.05:
		state_timer = 0.0
		replicate_state.rpc(global_position, rotation.y)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func replicate_state(server_position: Vector3, server_yaw: float) -> void:
	if multiplayer.is_server():
		return
	target_position = server_position
	target_yaw = server_yaw


func nearest_player() -> CharacterBody3D:
	var nearest: CharacterBody3D
	var nearest_distance := INF
	for player in players.get_players():
		var distance := global_position.distance_squared_to(player.global_position)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = player
	return nearest
