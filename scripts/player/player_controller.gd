extends CharacterBody3D
## Server-simulated player. Clients send bounded input and interpolate server state.

const MOVE_SPEED := 6.0
const SPRINT_SPEED := 9.0
const GRAVITY := 24.0
const INPUT_SEND_INTERVAL := 1.0 / 30.0
const STATE_SEND_INTERVAL := 1.0 / 20.0
const MOUSE_SENSITIVITY := 0.001
const MIN_AIM_PITCH := deg_to_rad(-75.0)
const MAX_AIM_PITCH := deg_to_rad(75.0)
const JUMP_VELOCITY := 8.0

@export var peer_id := 1
@export var team_id := 0
@export var player_color := Color.WHITE
@export var camera_offset := 4.5

@onready var visual: MeshInstance3D = $Torso/Armature/Skeleton3D/Torso
@onready var head: Node3D = $Torso/Armature/Skeleton3D/head_bone
@onready var head_visual: MeshInstance3D =$Torso/Armature/Skeleton3D/head_bone/HeadVisual
@onready var arm_visual: MeshInstance3D = $Torso/Armature/Skeleton3D/left_hand_bone/left_hand
@onready var arm_visual2: MeshInstance3D = $Torso/Armature/Skeleton3D/right_hand_bone/right_hand
@onready var skeleton: Skeleton3D = $Torso/Armature/Skeleton3D
@onready var head_bone_index: int = skeleton.find_bone("Head")
@onready var camera: Camera3D = $Torso/Armature/Skeleton3D/head_bone/CameraHolder/Camera3D
@onready var weapon_muzzle: Node3D = $Torso/Armature/Skeleton3D/left_hand_bone/Weapon/rifle_AR15/muzzle
@onready var projectile_service: ProjectileService = get_node("/root/GameRoot/World/ProjectileService")
@onready var state: PlayerState = $State
@onready var combat_service: CombatService = get_node("/root/GameRoot/CombatService")
@onready var interaction_service: InteractionService = get_node("/root/GameRoot/InteractionService")
@onready var weapon_controller: WeaponController = $Torso/Armature/Skeleton3D/left_hand_bone/Weapon
@onready var footsteps: AudioStreamPlayer3D = $Footsteps

var move_input := Vector2.ZERO
var sprint_input := false
var input_sequence := 0
var last_received_sequence := -1
var last_input_received_msec := 0
var input_timer := 0.0
var state_timer := 0.0
var jump_queued := false
var fire_queued := false
var interact_queued := false
var reload_queued := false
var next_client_shot_id := 1
var input_disabled := false
var menu_open := false
var server_is_on_floor: bool = true
var target_position := Vector3.ZERO
var target_yaw := 0.0
var target_pitch := 0.0
var server_aim_pitch := 0.0


func _ready() -> void:
	state.peer_id = peer_id
	state.team_id = team_id
	if multiplayer.is_server():
		weapon_controller.initialize_starter_loadout()
	else:
		weapon_controller.initialize_client_ammo_prediction()
	var material := StandardMaterial3D.new()
	material.albedo_color = player_color
	visual.material_override = material
	head_visual.material_override = material
	arm_visual.material_override = material
	arm_visual2.material_override = material
	camera.current = peer_id == multiplayer.get_unique_id() and DisplayServer.get_name() != "headless"
	camera.position.z = 0.0
	if camera.current:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	target_position = global_position
	target_yaw = rotation.y
	target_pitch = server_aim_pitch


func _input(event: InputEvent) -> void:
	if input_disabled or menu_open or peer_id != multiplayer.get_unique_id() or DisplayServer.get_name() == "headless":
		return
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and camera.current:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotation.y -= event.relative.x * MOUSE_SENSITIVITY
		server_aim_pitch = clampf(
			server_aim_pitch - event.relative.y * MOUSE_SENSITIVITY,
			MIN_AIM_PITCH,
			MAX_AIM_PITCH
		)
		set_head_aim_pitch(server_aim_pitch)


func _physics_process(delta: float) -> void:
	if input_disabled or state.status == PlayerState.LifeStatus.ELIMINATED:
		return
	if peer_id == multiplayer.get_unique_id() and not menu_open:
		if Input.is_action_just_pressed("jump"):
			jump_queued = true
		if weapon_controller.is_automatic():
			if multiplayer.is_server():
				fire_queued = Input.is_action_pressed("fire")
			elif Input.is_action_pressed("fire") and weapon_controller.can_client_fire():
				fire_queued = true
		elif Input.is_action_just_pressed("fire"):
			fire_queued = true
		sprint_input = Input.is_action_pressed("sprint")
		if Input.is_action_just_pressed("interact"):
			interact_queued = true
		if Input.is_action_just_pressed("reload"):
			reload_queued = true
		if Input.is_action_just_pressed("switch_perspective"):
			switch_perspective()
	elif peer_id == multiplayer.get_unique_id():
		move_input = Vector2.ZERO
		sprint_input = false
		jump_queued = false
		fire_queued = false
		interact_queued = false
		reload_queued = false
	if multiplayer.is_server():
		if peer_id == multiplayer.get_unique_id():
			move_input = read_local_movement()
			set_head_aim_pitch(server_aim_pitch)
			if fire_queued:
				combat_service.fire_for_peer(peer_id)
				if not weapon_controller.is_automatic():
					fire_queued = false
			if interact_queued:
				interaction_service.interact_for_peer(peer_id)
				interact_queued = false
			if reload_queued:
				if weapon_controller.reload():
					weapon_controller.broadcast_reload_sound(peer_id)
				reload_queued = false
		simulate_server_movement(delta)
		state_timer += delta
		if state_timer >= STATE_SEND_INTERVAL:
			state_timer = 0.0
			replicate_state.rpc(global_position, rotation.y, server_aim_pitch, velocity, is_on_floor())
	else:
		if peer_id == multiplayer.get_unique_id():
			if fire_queued:
				request_local_fire()
				fire_queued = false
			read_and_send_client_input(delta)
		global_position = global_position.lerp(target_position, minf(delta * 14.0, 1.0))
		if peer_id != multiplayer.get_unique_id():
			rotation.y = lerp_angle(rotation.y, target_yaw, minf(delta * 14.0, 1.0))
			set_head_aim_pitch(lerp_angle(get_head_aim_pitch(), target_pitch, minf(delta * 14.0, 1.0)))
	update_footsteps()


func update_footsteps() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var moving := Vector2(velocity.x, velocity.z).length() > 0.2
	var grounded: bool = is_on_floor() if multiplayer.is_server() else server_is_on_floor
	var should_play := moving and grounded and state.status == PlayerState.LifeStatus.ALIVE
	if should_play and not footsteps.playing:
		footsteps.play()
	elif not should_play and footsteps.playing:
		footsteps.stop()


func read_local_movement() -> Vector2:
	if menu_open:
		return Vector2.ZERO
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back").limit_length(1.0)


func request_local_fire() -> void:
	if not weapon_controller.consume_client_round():
		return
	var client_shot_id := next_client_shot_id
	next_client_shot_id += 1
	var muzzle_position := weapon_muzzle.global_position
	var client_yaw := rotation.y
	var client_pitch := server_aim_pitch
	var bullet_definition := weapon_controller.definition.bullet
	if bullet_definition != null:
		weapon_controller.play_predicted_shot_sound()
		var local_direction := Vector3(0.0, sin(client_pitch), -cos(client_pitch))
		var aim_direction: Vector3 = global_transform.basis * local_direction
		var initial_velocity := aim_direction.normalized() * bullet_definition.muzzle_velocity
		projectile_service.create_predicted_projectile_visual(
			client_shot_id,
			peer_id,
			muzzle_position,
			initial_velocity,
			bullet_definition.gravity_scale,
			bullet_definition.maximum_range
		)
	combat_service.request_fire.rpc_id(1, client_shot_id, muzzle_position, client_yaw, client_pitch)


func disable_after_elimination() -> void:
	input_disabled = true
	set_process_input(false)
	set_physics_process(false)


func get_head_aim_pitch() -> float:
	if head_bone_index < 0:
		return server_aim_pitch
	return skeleton.get_bone_pose_rotation(head_bone_index).get_euler().x


func set_head_aim_pitch(pitch: float) -> void:
	if head_bone_index >= 0:
		skeleton.set_bone_pose_rotation(head_bone_index, Quaternion(Vector3.RIGHT, pitch))


func reset_for_playtest(spawn_position: Vector3) -> void:
	teleport_for_playtest(spawn_position)
	velocity = Vector3.ZERO
	move_input = Vector2.ZERO
	sprint_input = false
	jump_queued = false
	input_disabled = false
	state.status = PlayerState.LifeStatus.ALIVE
	var health := get_node_or_null("Health") as HealthComponent
	if health != null:
		health.current_health = health.maximum_health
		health.is_incapacitated = false
		health.health_changed.emit(health.current_health, health.maximum_health)
	set_process_input(true)
	set_physics_process(true)
	show_respawned.rpc()
	show_respawned()


func teleport_for_playtest(spawn_position: Vector3) -> void:
	global_position = spawn_position
	velocity = Vector3.ZERO
	if not multiplayer.is_server():
		target_position = spawn_position


@rpc("authority", "call_remote", "reliable")
func show_respawned() -> void:
	if peer_id == multiplayer.get_unique_id():
		var elimination_screen := get_node_or_null("/root/GameRoot/EliminationScreen") as CanvasLayer
		if elimination_screen != null:
			elimination_screen.visible = false


func read_and_send_client_input(delta: float) -> void:
	input_timer += delta
	if input_timer < INPUT_SEND_INTERVAL:
		return
	input_timer = 0.0
	input_sequence += 1
	var input_vector := read_local_movement()
	submit_input.rpc_id(
		1,
		input_sequence,
		input_vector,
		rotation.y,
		server_aim_pitch,
		jump_queued,
		not menu_open and Input.is_action_pressed("sprint")
	)
	jump_queued = false
	if interact_queued:
		interaction_service.request_interaction.rpc_id(1)
		interact_queued = false
	if reload_queued:
		if weapon_controller.predict_client_reload():
			weapon_controller.play_predicted_reload_sound()
		combat_service.request_reload.rpc_id(1)
		reload_queued = false


func simulate_server_movement(delta: float) -> void:
	var is_alive := state.status == PlayerState.LifeStatus.ALIVE
	if not is_alive:
		move_input = Vector2.ZERO
		sprint_input = false
	if jump_queued:
		if can_start_jump(true, is_on_floor(), is_alive):
			velocity.y = JUMP_VELOCITY
		jump_queued = false
	var direction := global_transform.basis * Vector3(move_input.x, 0.0, move_input.y)
	direction.y = 0.0
	direction = direction.limit_length(1.0)
	var movement_speed := SPRINT_SPEED if sprint_input else MOVE_SPEED
	velocity.x = direction.x * movement_speed
	velocity.z = direction.z * movement_speed
	if is_on_floor() and velocity.y <= 0.0:
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()


static func can_start_jump(jump_pressed: bool, is_grounded: bool, is_alive: bool) -> bool:
	return jump_pressed and is_grounded and is_alive


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func submit_input(
	sequence: int,
	input_vector: Vector2,
	client_yaw: float,
	client_pitch: float,
	jump_pressed: bool,
	sprint_pressed: bool = false
) -> void:
	if (
		not multiplayer.is_server()
		or state.status != PlayerState.LifeStatus.ALIVE
		or sequence <= last_received_sequence
	):
		return
	if multiplayer.get_remote_sender_id() != peer_id:
		return
	var now := Time.get_ticks_msec()
	if now - last_input_received_msec < 5:
		return
	last_received_sequence = sequence
	if not is_finite(client_yaw) or not is_finite(client_pitch):
		return
	rotation.y = wrapf(client_yaw, -PI, PI)
	server_aim_pitch = clampf(client_pitch, MIN_AIM_PITCH, MAX_AIM_PITCH)
	set_head_aim_pitch(server_aim_pitch)
	last_input_received_msec = now
	if is_finite(input_vector.x) and is_finite(input_vector.y):
		move_input = input_vector.limit_length(1.0)
	sprint_input = sprint_pressed
	if jump_pressed:
		jump_queued = true


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func replicate_state(
	server_position: Vector3,
	server_yaw: float,
	server_pitch: float,
	server_velocity: Vector3,
	server_grounded: bool = true
) -> void:
	if multiplayer.is_server():
		return
	target_position = server_position
	target_yaw = server_yaw
	target_pitch = server_pitch
	velocity = server_velocity
	server_is_on_floor = server_grounded

func switch_perspective() -> void:
	if camera.position.z == 0.0:
		camera.position.z = camera_offset
	else:
		camera.position.z = 0.0
	print("switched camera")
