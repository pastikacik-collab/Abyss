extends CharacterBody3D
## Server-driven bot. Practice bots wander without attacking players.

const MOVE_SPEED := 3.0
const ATTACK_DISTANCE := 1.5
const PRACTICE_MOVE_SPEED := 2.0
const PRACTICE_WANDER_RADIUS := 3.2
const PRACTICE_ARRIVAL_DISTANCE := 0.35

@export var bot_id := 0
@export var practice_mode := false

@onready var players: PlayerRegistry = get_node("/root/GameRoot/World/Players")
@onready var match_director: MatchDirector = get_node("/root/GameRoot/MatchDirector")

var attack_timer := 0.0
var state_timer := 0.0
var target_position := Vector3.ZERO
var target_yaw := 0.0
## Client: the server's tick of the newest state, and the tick this bot is shown at (HitboxHistory).
var target_tick: float = 0.0
var shown_tick: float = 0.0
var wander_center := Vector3.ZERO
var wander_target := Vector3.ZERO
var wander_pause := 0.0
var wander_random := RandomNumberGenerator.new()
var last_position := Vector3.ZERO


func _ready() -> void:
	add_to_group("bots")
	var state := get_node("State") as PlayerState
	state.peer_id = -bot_id
	state.team_id = -1
	target_position = global_position
	last_position = global_position
	wander_center = global_position
	wander_random.randomize()
	_choose_wander_target()


func _physics_process(delta: float) -> void:
	simulate(delta)
	move_body(delta)


## The legs follow how far the bot really got, so clients need no velocity from the server.
func move_body(delta: float) -> void:
	var body := get_node_or_null(^"Body") as CharacterRig
	if body == null or delta <= 0.0:
		return
	var travelled := (global_position - last_position) / delta
	last_position = global_position
	# A jump in position is a spawn or a correction, not running.
	if travelled.length() < MOVE_SPEED * 4.0:
		body.move_legs(delta, travelled, global_rotation.y, absf(travelled.y) < 3.0)


func simulate(delta: float) -> void:
	if not multiplayer.is_server():
		global_position = global_position.lerp(target_position, minf(delta * 14.0, 1.0))
		shown_tick = HitboxHistory.follow_tick(shown_tick, target_tick, minf(delta * 14.0, 1.0))
		rotation.y = lerp_angle(rotation.y, target_yaw, minf(delta * 14.0, 1.0))
		return
	state_timer += delta
	if practice_mode:
		_simulate_practice_wander(delta)
		if state_timer >= 0.05:
			state_timer = 0.0
			replicate_state.rpc(global_position, rotation.y, Engine.get_physics_frames())
		return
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
				show_punch.rpc()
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
		replicate_state.rpc(global_position, rotation.y, Engine.get_physics_frames())


@rpc("authority", "call_local", "reliable")
func show_punch() -> void:
	var body := get_node_or_null(^"Body") as CharacterRig
	if body != null:
		body.punch()


## Every peer: the body stays behind for a while, the bot itself goes.
@rpc("authority", "call_local", "reliable")
func fall_down(body_velocity: Vector3 = Vector3.ZERO, push: Vector3 = Vector3.ZERO) -> void:
	var body := get_node_or_null(^"Body") as CharacterRig
	if body != null:
		body.fall_down(get_parent().get_parent(), body_velocity, push)


func _simulate_practice_wander(delta: float) -> void:
	if wander_pause > 0.0:
		wander_pause = maxf(wander_pause - delta, 0.0)
		velocity.x = move_toward(velocity.x, 0.0, PRACTICE_MOVE_SPEED * 5.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, PRACTICE_MOVE_SPEED * 5.0 * delta)
	else:
		var offset := wander_target - global_position
		offset.y = 0.0
		if offset.length() <= PRACTICE_ARRIVAL_DISTANCE:
			wander_pause = wander_random.randf_range(0.35, 1.0)
			_choose_wander_target()
		else:
			var direction := offset.normalized()
			velocity.x = direction.x * PRACTICE_MOVE_SPEED
			velocity.z = direction.z * PRACTICE_MOVE_SPEED
			rotation.y = atan2(-direction.x, -direction.z)

	if is_on_floor() and velocity.y <= 0.0:
		velocity.y = 0.0
	else:
		velocity.y -= 24.0 * delta
	move_and_slide()


func _choose_wander_target() -> void:
	var angle := wander_random.randf_range(0.0, TAU)
	var radius := sqrt(wander_random.randf()) * PRACTICE_WANDER_RADIUS
	wander_target = wander_center + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func replicate_state(server_position: Vector3, server_yaw: float, server_tick: int = 0) -> void:
	if multiplayer.is_server():
		return
	target_position = server_position
	target_yaw = server_yaw
	target_tick = float(server_tick)


func nearest_player() -> CharacterBody3D:
	var nearest: CharacterBody3D
	var nearest_distance := INF
	for player in players.get_players():
		var distance := global_position.distance_squared_to(player.global_position)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = player
	return nearest
