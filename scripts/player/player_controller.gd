extends CharacterBody3D
## Server-simulated player. Clients send bounded input and interpolate server state.

const MOVE_SPEED := 6.0
const GRAVITY := 24.0
const INPUT_SEND_INTERVAL := 1.0 / 30.0
const STATE_SEND_INTERVAL := 1.0 / 20.0
const MOUSE_SENSITIVITY := 0.002
const MAX_TURN_RATE := 720.0

@export var peer_id := 1
@export var team_id := 0
@export var player_color := Color.WHITE

@onready var _visual: MeshInstance3D = $Visual
@onready var _camera: Camera3D = $CameraPivot/Camera3D
@onready var _camera_pivot: Node3D = $CameraPivot
@onready var _state: PlayerState = $State
@onready var _combat_service: CombatService = get_node("/root/GameRoot/CombatService")
@onready var _extraction_service: ExtractionService = get_node("/root/GameRoot/ExtractionService")

var _move_input := Vector2.ZERO
var _input_sequence := 0
var _last_received_sequence := -1
var _last_input_received_msec := 0
var _input_timer := 0.0
var _state_timer := 0.0
var _target_position := Vector3.ZERO
var _target_yaw := 0.0
var _target_pitch := 0.0
var server_aim_pitch := 0.0


func _ready() -> void:
	_state.peer_id = peer_id
	_state.team_id = team_id
	var material := StandardMaterial3D.new()
	material.albedo_color = player_color
	_visual.material_override = material
	_camera.current = peer_id == multiplayer.get_unique_id() and DisplayServer.get_name() != "headless"
	_camera.rotation.x = deg_to_rad(-10.0)
	if _camera.current:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_target_position = global_position
	_target_yaw = rotation.y
	_target_pitch = _camera_pivot.rotation.x


func _input(event: InputEvent) -> void:
	if peer_id != multiplayer.get_unique_id() or DisplayServer.get_name() == "headless":
		return
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and _camera.current:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotation.y -= event.relative.x * MOUSE_SENSITIVITY
		_camera_pivot.rotation.x = clampf(
			_camera_pivot.rotation.x - event.relative.y * MOUSE_SENSITIVITY,
			deg_to_rad(-20.0),
			deg_to_rad(60.0)
		)


func _physics_process(delta: float) -> void:
	if multiplayer.is_server():
		if peer_id == multiplayer.get_unique_id():
			_move_input = _read_local_movement()
			server_aim_pitch = _camera_pivot.rotation.x
			if Input.is_action_just_pressed("fire"):
				_combat_service.fire_for_peer(peer_id)
			if Input.is_action_just_pressed("interact"):
				_extraction_service.request_for_peer(peer_id, "test_exit")
		_simulate_server_movement(delta)
		_state_timer += delta
		if _state_timer >= STATE_SEND_INTERVAL:
			_state_timer = 0.0
			replicate_state.rpc(global_position, rotation.y, server_aim_pitch, velocity)
	else:
		if peer_id == multiplayer.get_unique_id():
			_read_and_send_client_input(delta)
		global_position = global_position.lerp(_target_position, minf(delta * 14.0, 1.0))
		rotation.y = lerp_angle(rotation.y, _target_yaw, minf(delta * 14.0, 1.0))
		if peer_id != multiplayer.get_unique_id():
			_camera_pivot.rotation.x = lerp_angle(_camera_pivot.rotation.x, _target_pitch, minf(delta * 14.0, 1.0))


func _read_local_movement() -> Vector2:
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back").limit_length(1.0)


func _read_and_send_client_input(delta: float) -> void:
	_input_timer += delta
	if _input_timer < INPUT_SEND_INTERVAL:
		return
	_input_timer = 0.0
	_input_sequence += 1
	var input_vector := _read_local_movement()
	_submit_input.rpc_id(1, _input_sequence, input_vector, rotation.y, _camera_pivot.rotation.x)
	if Input.is_action_just_pressed("fire"):
		_combat_service.request_fire.rpc_id(1)
	if Input.is_action_just_pressed("interact"):
		_extraction_service.request_extraction.rpc_id(1, "test_exit")


func _simulate_server_movement(delta: float) -> void:
	if _state.status != PlayerState.LifeStatus.ALIVE:
		_move_input = Vector2.ZERO
	var direction := global_transform.basis * Vector3(_move_input.x, 0.0, _move_input.y)
	direction.y = 0.0
	direction = direction.limit_length(1.0)
	velocity.x = direction.x * MOVE_SPEED
	velocity.z = direction.z * MOVE_SPEED
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _submit_input(sequence: int, input_vector: Vector2, client_yaw: float, client_pitch: float) -> void:
	if not multiplayer.is_server() or sequence <= _last_received_sequence:
		return
	if multiplayer.get_remote_sender_id() != peer_id:
		return
	var now := Time.get_ticks_msec()
	if now - _last_input_received_msec < 5:
		return
	_last_received_sequence = sequence
	if not is_finite(client_yaw) or not is_finite(client_pitch):
		return
	var elapsed_seconds := maxf(float(now - _last_input_received_msec) / 1000.0, INPUT_SEND_INTERVAL)
	var yaw_delta := wrapf(client_yaw - rotation.y + PI, 0.0, TAU) - PI
	rotation.y += clampf(yaw_delta, -deg_to_rad(MAX_TURN_RATE) * elapsed_seconds, deg_to_rad(MAX_TURN_RATE) * elapsed_seconds)
	var pitch_delta := client_pitch - server_aim_pitch
	server_aim_pitch += clampf(pitch_delta, -deg_to_rad(MAX_TURN_RATE) * elapsed_seconds, deg_to_rad(MAX_TURN_RATE) * elapsed_seconds)
	server_aim_pitch = clampf(server_aim_pitch, deg_to_rad(-20.0), deg_to_rad(60.0))
	_camera_pivot.rotation.x = server_aim_pitch
	_last_input_received_msec = now
	if is_finite(input_vector.x) and is_finite(input_vector.y):
		_move_input = input_vector.limit_length(1.0)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func replicate_state(server_position: Vector3, server_yaw: float, server_pitch: float, server_velocity: Vector3) -> void:
	if multiplayer.is_server():
		return
	_target_position = server_position
	_target_yaw = server_yaw
	_target_pitch = server_pitch
	velocity = server_velocity
