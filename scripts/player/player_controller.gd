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
const ADS_BLEND_SPEED := 3.0
const LEAN_BLEND_SPEED := 4.0
const CROUCH_BLEND_SPEED := 5.0
const CROUCH_SPEED := 3.0
const RECOIL_RECOVERY_SPEED := 0.45
const RECOIL_PITCH_RECOVERY_SPEED := 1.5
const RECOIL_RECOVERY_DURATION := 0.5
## About 0.6 m high with GRAVITY.
const JUMP_VELOCITY := 5.5
## Steepest ground the player can walk up (trench sides, terrain hills). Steeper is a wall they
## slide along.
const MAX_WALKABLE_SLOPE_DEGREES := 55.0
## How far down the player is kept stuck to the ground when walking over bumps and down slopes.
const FLOOR_SNAP_LENGTH := 0.35
## Seconds from one jump until the next is allowed.
const JUMP_COOLDOWN := 1.5
## Camera roll at a full lean. Any other roll from the animations (the head tilting into the
## sights when aiming) is taken out so the view stays level.
const LEAN_CAMERA_ROLL_DEGREES := 15.0

@export var peer_id := 1
@export var player_name := "Player"
@export var team_id := 0
@export var player_color := Color.WHITE
@export var camera_offset := 4.5
@export_range(30.0, 100.0, 1.0) var ads_fov := 60.0

@onready var visual: MeshInstance3D = $Torso/Armature/Skeleton3D/Torso
@onready var head: Node3D = $Torso/Armature/Skeleton3D/head_bone
@onready var head_visual: MeshInstance3D =$Torso/Armature/Skeleton3D/head_bone/HeadVisual
@onready var arm_visual: MeshInstance3D = $Torso/Armature/Skeleton3D/left_hand_bone/left_hand
@onready var arm_visual2: MeshInstance3D = $Torso/Armature/Skeleton3D/right_hand_bone/right_hand
@onready var armor_plate: MeshInstance3D = $Torso/Armature/Skeleton3D/torso_bone/ArmorPlate
@onready var armor_helmet: MeshInstance3D = $Torso/Armature/Skeleton3D/head_bone/ArmorHelmet
@onready var skeleton: Skeleton3D = $Torso/Armature/Skeleton3D
@onready var head_bone_index: int = skeleton.find_bone("Head")
@onready var camera: Camera3D = $Torso/Armature/Skeleton3D/head_bone/CameraHolder/Camera3D
@onready var animation_tree: AnimationTree = $Torso/AnimationTree
@onready var state: PlayerState = $State
## Looked up by path: tests compile this script before the autoload names exist.
@onready var game_settings: Node = get_node("/root/GameSettings")
@onready var interaction_service: InteractionService = get_node("/root/GameRoot/InteractionService")
@onready var footsteps: AudioStreamPlayer3D = $Footsteps
@onready var sprint_footsteps: AudioStreamPlayer3D = $SprintFootsteps
## What the player has equipped; its first slots are the hotbar.
@onready var hotbar: ItemContainer = $Inventory
@onready var equipment: EquipmentController = $Equipment
@onready var armor: ArmorComponent = $Armor

## True while a gun is the selected hotbar item.
var weapon_equipped: bool:
	get:
		return get_equipped_weapon() != null

var move_input := Vector2.ZERO
var sprint_input := false
var input_sequence := 0
var last_received_sequence := -1
var last_input_received_msec := 0
var input_timer := 0.0
var state_timer := 0.0
var jump_queued := false
## Server: time (ticks msec) the next jump is allowed.
var next_jump_msec: int = 0
var interact_queued := false
var input_disabled := false
var menu_open := false
## False when the match mode hands out no free items (Team Deathmatch rounds: players buy them).
## Set from the spawn data on every peer, and by the server before each respawn.
var gets_starting_loadout: bool = true
var server_is_on_floor: bool = true
var target_position := Vector3.ZERO
var target_yaw := 0.0
var target_pitch := 0.0
var server_aim_pitch := 0.0
var server_aim_yaw := 0.0
var recoil_pitch_offset := 0.0
var recoil_yaw_offset := 0.0
var recoil_recovery_remaining := 0.0
var ads_active := false
var server_ads_active := false
var ads_blend_value := 0.0
var default_camera_fov := 80.0
var crouch_active := false
var server_crouch_active := false
var crouch_blend_value := 0.0
var lean_target := 0.0
var server_lean_target := 0.0
var lean_blend_value := 0.0


func _ready() -> void:
	configure_ground_movement()
	equipment.equipped_changed.connect(_on_equipped_changed)
	equipment.initialize()
	state.peer_id = peer_id
	state.team_id = team_id
	armor.armor_changed.connect(show_armor)
	show_armor()
	paint(player_color)
	animation_tree.active = true
	skeleton.skeleton_updated.connect(level_camera)
	camera.current = peer_id == multiplayer.get_unique_id() and DisplayServer.get_name() != "headless"
	default_camera_fov = camera.fov
	camera.position.z = 0.0
	if camera.current:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	target_position = global_position
	server_aim_yaw = rotation.y
	target_yaw = get_effective_aim_yaw()
	target_pitch = server_aim_pitch
	set_head_aim_pitch(server_aim_pitch)


func _input(event: InputEvent) -> void:
	if input_disabled or menu_open or peer_id != multiplayer.get_unique_id() or DisplayServer.get_name() == "headless":
		return
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			set_ads_active(event.pressed and equipment.current_supports_ads())
		if event.pressed and camera.current:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sensitivity: float = MOUSE_SENSITIVITY * float(game_settings.call("get_mouse_sensitivity"))
		server_aim_yaw -= event.relative.x * sensitivity
		server_aim_pitch = clampf(
			server_aim_pitch - event.relative.y * sensitivity,
			MIN_AIM_PITCH,
			MAX_AIM_PITCH
		)
		set_head_aim_pitch(get_effective_aim_pitch())


func _physics_process(delta: float) -> void:
	if input_disabled or state.status == PlayerState.LifeStatus.ELIMINATED:
		return
	update_ads_blend(delta)
	update_lean_blend(delta)
	update_crouch_blend(delta)
	update_weapon_recoil_recovery(delta)
	if peer_id == multiplayer.get_unique_id() and not menu_open:
		if Input.is_action_just_pressed("crouch"):
			set_crouch_active(not crouch_active)
		if Input.is_action_just_pressed("lean_left"):
			set_lean_target(0.0 if lean_target == -1.0 else -1.0)
		elif Input.is_action_just_pressed("lean_right"):
			set_lean_target(0.0 if lean_target == 1.0 else 1.0)
		if Input.is_action_just_pressed("jump"):
			jump_queued = true
		sprint_input = Input.is_action_pressed("sprint")
		if Input.is_action_just_pressed("interact"):
			interact_queued = true
		if Input.is_action_just_pressed("switch_perspective"):
			switch_perspective()
		read_hotbar_selection()
		equipment.handle_local_input()
	elif peer_id == multiplayer.get_unique_id():
		move_input = Vector2.ZERO
		set_lean_target(0.0)
		sprint_input = false
		jump_queued = false
		interact_queued = false
	if multiplayer.is_server():
		if peer_id == multiplayer.get_unique_id():
			move_input = read_local_movement()
			rotation.y = get_effective_aim_yaw()
			set_head_aim_pitch(get_effective_aim_pitch())
			if interact_queued:
				interaction_service.interact_locally(self)
				interact_queued = false
		simulate_server_movement(delta)
		state_timer += delta
		if state_timer >= STATE_SEND_INTERVAL:
			state_timer = 0.0
			replicate_state.rpc(
				global_position,
				get_effective_aim_yaw(),
				get_effective_aim_pitch(),
				velocity,
				is_on_floor(),
				server_ads_active,
				server_lean_target,
				server_crouch_active,
				hotbar.selected_slot
			)
	else:
		if peer_id == multiplayer.get_unique_id():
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
	# Speed tells sprinting from walking on every peer, without replicating the sprint key.
	var sprinting := should_play and is_sprint_speed(Vector2(velocity.x, velocity.z).length())
	set_footsteps_playing(footsteps, should_play and not sprinting)
	set_footsteps_playing(sprint_footsteps, sprinting)


static func is_sprint_speed(horizontal_speed: float) -> bool:
	return horizontal_speed > (MOVE_SPEED + SPRINT_SPEED) * 0.5


static func set_footsteps_playing(player: AudioStreamPlayer3D, should_play: bool) -> void:
	if should_play and not player.playing:
		player.play()
	elif not should_play and player.playing:
		player.stop()


func read_hotbar_selection() -> void:
	for number in range(hotbar.hotbar_size + ItemContainer.QUICK_ITEMS.size()):
		var action := "hotbar_%d" % (number + 1)
		if InputMap.has_action(action) and Input.is_action_just_pressed(action):
			var quick := number - hotbar.hotbar_size
			select_hotbar_slot(number if quick < 0 else ItemContainer.QUICK_SLOT_BASE + quick)
			return


## Local player selection: applied immediately, then confirmed by the server.
func select_hotbar_slot(index: int) -> void:
	if not equipment.can_select(index) or not hotbar.select_slot(index):
		return
	if not multiplayer.is_server():
		request_hotbar_slot.rpc_id(1, index)


@rpc("any_peer", "call_remote", "reliable")
func request_hotbar_slot(index: int) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	if equipment.can_select(index):
		hotbar.select_slot(index)
	elif peer_id in multiplayer.get_peers():
		correct_hotbar_slot.rpc_id(peer_id, hotbar.selected_slot)


## Owner: the server refused our selection (that grenade was already gone), or put a bought gun in
## hand; this is the real one.
@rpc("authority", "call_remote", "reliable")
func correct_hotbar_slot(index: int) -> void:
	hotbar.select_slot(index)


## Switching to something that can't aim (a grenade, an empty slot) drops out of ADS.
func _on_equipped_changed(_equippable: Equippable) -> void:
	if not equipment.current_supports_ads():
		set_ads_active(false)


## The gun in hand, or null when the selected slot isn't a gun.
func get_equipped_weapon() -> Firearm:
	return equipment.get_equipped_weapon() if equipment != null else null


func read_local_movement() -> Vector2:
	if menu_open:
		return Vector2.ZERO
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back").limit_length(1.0)


func disable_after_elimination() -> void:
	input_disabled = true
	set_process_input(false)
	set_physics_process(false)


## After each skeleton pose: keeps where the head looks but takes the animation's roll out of the
## view, leaving only the lean's tilt.
func level_camera() -> void:
	# The skeleton can still update while a dead or removed body is leaving the tree.
	if not camera.is_inside_tree() or not camera.current:
		return
	var camera_basis := camera.global_basis
	var forward := -camera_basis.z.normalized()
	var right := forward.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		return
	right = right.normalized()
	var level := Basis(right, right.cross(forward), -forward)
	var roll := deg_to_rad(LEAN_CAMERA_ROLL_DEGREES) * lean_blend_value
	camera.global_basis = level.rotated(forward, roll).scaled(camera_basis.get_scale())


## Where the eye is: the first-person camera.
func get_eye_position() -> Vector3:
	return camera.global_position


func get_head_aim_pitch() -> float:
	if head_bone_index < 0:
		return server_aim_pitch
	return skeleton.get_bone_pose_rotation(head_bone_index).get_euler().x


func set_head_aim_pitch(pitch: float) -> void:
	var normalized_pitch := clampf(pitch / MAX_AIM_PITCH, -1.0, 1.0)
	animation_tree.set("parameters/BlendAimPitch/blend_position", normalized_pitch)


func apply_weapon_recoil(
	shot_id: int = -1,
	vertical_recoil_degrees: float = 1.2,
	horizontal_recoil_degrees: float = 0.4
) -> void:
	play_recoil_animation()
	recoil_recovery_remaining = RECOIL_RECOVERY_DURATION
	if shot_id < 0:
		shot_id = Time.get_ticks_msec()
	var recoil_rng := RandomNumberGenerator.new()
	recoil_rng.seed = (peer_id * 73856093) ^ (shot_id * 19349663)
	var horizontal_kick := recoil_rng.randf_range(
		-horizontal_recoil_degrees,
		horizontal_recoil_degrees
	)
	# Add a short-lived aim offset; recovery preserves the player's live aim.
	recoil_pitch_offset = minf(
		recoil_pitch_offset + deg_to_rad(vertical_recoil_degrees),
		MAX_AIM_PITCH - server_aim_pitch
	)
	recoil_yaw_offset += deg_to_rad(horizontal_kick)
	set_head_aim_pitch(get_effective_aim_pitch())


@rpc("authority", "call_local", "reliable")
func play_recoil_animation() -> void:
	animation_tree.set("parameters/recoil/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)


func play_reload_animation_for_all() -> void:
	if multiplayer.is_server():
		play_reload_animation.rpc()
	else:
		play_reload_animation()


@rpc("authority", "call_local", "reliable")
func play_reload_animation() -> void:
	animation_tree.set("parameters/rifle_reload/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)


func get_effective_aim_pitch() -> float:
	return clampf(server_aim_pitch + recoil_pitch_offset, MIN_AIM_PITCH, MAX_AIM_PITCH)


func apply_requested_aim(client_yaw: float, client_pitch: float) -> void:
	server_aim_yaw = wrapf(client_yaw - recoil_yaw_offset, -PI, PI)
	rotation.y = get_effective_aim_yaw()
	server_aim_pitch = clampf(client_pitch - recoil_pitch_offset, MIN_AIM_PITCH, MAX_AIM_PITCH)
	set_head_aim_pitch(get_effective_aim_pitch())


func get_effective_aim_yaw() -> float:
	return wrapf(server_aim_yaw + recoil_yaw_offset, -PI, PI)


func update_weapon_recoil_recovery(delta: float) -> void:
	if recoil_recovery_remaining > 0.0:
		var pitch_recovery := minf(RECOIL_PITCH_RECOVERY_SPEED * delta, 1.0)
		recoil_pitch_offset = lerpf(recoil_pitch_offset, 0.0, pitch_recovery)
		if absf(recoil_pitch_offset) < 0.0001:
			recoil_pitch_offset = 0.0
		recoil_recovery_remaining = maxf(recoil_recovery_remaining - delta, 0.0)
	var yaw_recovery := minf(RECOIL_RECOVERY_SPEED * delta, 1.0)
	recoil_yaw_offset = lerpf(recoil_yaw_offset, 0.0, yaw_recovery)
	if peer_id == multiplayer.get_unique_id():
		rotation.y = get_effective_aim_yaw()
	set_head_aim_pitch(get_effective_aim_pitch())


func set_ads_active(active: bool) -> void:
	ads_active = active
	if multiplayer.is_server():
		server_ads_active = active


func update_ads_blend(delta: float) -> void:
	var target_blend := 1.0 if ads_active else 0.0
	ads_blend_value = move_toward(ads_blend_value, target_blend, ADS_BLEND_SPEED * delta)
	animation_tree.set("parameters/ads_blend/blend_amount", ads_blend_value)
	camera.fov = lerpf(default_camera_fov, get_ads_fov(), ads_blend_value)


## The held gun's sight FOV, else the player's default.
func get_ads_fov() -> float:
	var firearm := get_equipped_weapon()
	if firearm != null and firearm.definition != null and firearm.definition.ads_fov > 0.0:
		return firearm.definition.ads_fov
	return ads_fov


func set_lean_target(value: float) -> void:
	lean_target = clampf(value, -1.0, 1.0)
	if multiplayer.is_server():
		server_lean_target = lean_target


func update_lean_blend(delta: float) -> void:
	lean_blend_value = move_toward(lean_blend_value, lean_target, LEAN_BLEND_SPEED * delta)
	animation_tree.set("parameters/BlendLean/blend_position", lean_blend_value)


func set_crouch_active(active: bool) -> void:
	crouch_active = active
	if multiplayer.is_server():
		server_crouch_active = active
	if active:
		sprint_input = false


func update_crouch_blend(delta: float) -> void:
	var target_blend := 1.0 if crouch_active else 0.0
	crouch_blend_value = move_toward(crouch_blend_value, target_blend, CROUCH_BLEND_SPEED * delta)
	animation_tree.set("parameters/crouch_add/add_amount", crouch_blend_value)


func paint(color: Color) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	visual.material_override = material
	head_visual.material_override = material
	arm_visual.material_override = material
	arm_visual2.material_override = material


## The chest plate and the helmet show while they are worn, also once destroyed.
func show_armor() -> void:
	armor_plate.visible = armor.is_worn("torso")
	armor_helmet.visible = armor.is_worn("head")


## Server: puts this body on a team and repaints it, on every peer (also on peers that joined
## after it spawned, whose spawn data still has the old team).
func set_team_for_all(new_team_id: int, new_color: Color) -> void:
	apply_team.rpc(new_team_id, new_color)


@rpc("authority", "call_local", "reliable")
func apply_team(new_team_id: int, new_color: Color) -> void:
	team_id = new_team_id
	state.team_id = new_team_id
	player_color = new_color
	paint(new_color)


func reset_for_playtest(spawn_position: Vector3) -> void:
	teleport_for_playtest(spawn_position)
	velocity = Vector3.ZERO
	move_input = Vector2.ZERO
	sprint_input = false
	jump_queued = false
	set_lean_target(0.0)
	set_crouch_active(false)
	input_disabled = false
	state.status = PlayerState.LifeStatus.ALIVE
	state.actions_locked = false
	var health := get_node_or_null("Health") as HealthComponent
	if health != null:
		health.reset_health()
	(get_node("Bleeding") as BleedingComponent).reset()
	equipment.reset_loadout()
	set_process_input(true)
	set_physics_process(true)
	show_respawned.rpc()
	show_respawned()


func synchronize_peer_identity(new_peer_id: int) -> void:
	set_peer_identity.rpc(new_peer_id)


@rpc("authority", "call_local", "reliable")
func set_peer_identity(new_peer_id: int) -> void:
	peer_id = new_peer_id
	state.peer_id = new_peer_id
	camera.current = new_peer_id == multiplayer.get_unique_id() and DisplayServer.get_name() != "headless"


func teleport_for_playtest(spawn_position: Vector3) -> void:
	global_position = spawn_position
	velocity = Vector3.ZERO
	if not multiplayer.is_server():
		target_position = spawn_position


@rpc("authority", "call_remote", "reliable")
func show_respawned() -> void:
	if peer_id == multiplayer.get_unique_id():
		var pause_menu := get_node_or_null("/root/GameRoot/PauseMenu") as CanvasLayer
		if pause_menu != null:
			pause_menu.call("set_self_respawn_visible", false)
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
		get_effective_aim_yaw(),
		get_effective_aim_pitch(),
		jump_queued,
		not menu_open and Input.is_action_pressed("sprint"),
		Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT),
		lean_target,
		crouch_active
	)
	jump_queued = false
	if interact_queued:
		interaction_service.interact_locally(self)
		interact_queued = false
func simulate_server_movement(delta: float) -> void:
	var can_move := state.status == PlayerState.LifeStatus.ALIVE and not state.actions_locked
	if not can_move:
		move_input = Vector2.ZERO
		sprint_input = false
	if jump_queued:
		var now := Time.get_ticks_msec()
		if can_start_jump(true, is_on_floor(), can_move, now >= next_jump_msec):
			velocity.y = JUMP_VELOCITY
			next_jump_msec = now + int(JUMP_COOLDOWN * 1000.0)
		jump_queued = false
	var direction := global_transform.basis * Vector3(move_input.x, 0.0, move_input.y)
	direction.y = 0.0
	direction = direction.limit_length(1.0)
	var sprinting := sprint_input and can_sprint_with(move_input)
	var movement_speed := CROUCH_SPEED if server_crouch_active else (SPRINT_SPEED if sprinting else MOVE_SPEED)
	velocity.x = direction.x * movement_speed
	velocity.z = direction.z * movement_speed
	if is_on_floor() and velocity.y <= 0.0:
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()


## Walks up slopes to MAX_WALKABLE_SLOPE_DEGREES at full speed, stays on the ground over bumps,
## and slides along steeper walls instead of sticking to them.
func configure_ground_movement() -> void:
	floor_max_angle = deg_to_rad(MAX_WALKABLE_SLOPE_DEGREES)
	floor_snap_length = FLOOR_SNAP_LENGTH
	floor_constant_speed = true
	floor_stop_on_slope = true
	wall_min_slide_angle = deg_to_rad(5.0)


## Sprint only works while moving forward (W held): never straight sideways or backwards.
## W with A or D still sprints; W with S cancels out and doesn't.
static func can_sprint_with(movement_input: Vector2) -> bool:
	return movement_input.y < -0.1


static func can_start_jump(jump_pressed: bool, is_grounded: bool, is_alive: bool, cooldown_over: bool = true) -> bool:
	return jump_pressed and is_grounded and is_alive and cooldown_over


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func submit_input(
	sequence: int,
	input_vector: Vector2,
	client_yaw: float,
	client_pitch: float,
	jump_pressed: bool,
	sprint_pressed: bool = false,
	ads_pressed: bool = false,
	client_lean_target: float = 0.0,
	crouch_pressed: bool = false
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
	server_aim_yaw = wrapf(client_yaw - recoil_yaw_offset, -PI, PI)
	rotation.y = get_effective_aim_yaw()
	server_aim_pitch = clampf(client_pitch - recoil_pitch_offset, MIN_AIM_PITCH, MAX_AIM_PITCH)
	set_head_aim_pitch(get_effective_aim_pitch())
	set_ads_active(ads_pressed and equipment.current_supports_ads())
	set_crouch_active(crouch_pressed)
	if is_finite(client_lean_target):
		set_lean_target(client_lean_target)
	last_input_received_msec = now
	if is_finite(input_vector.x) and is_finite(input_vector.y):
		move_input = input_vector.limit_length(1.0)
	sprint_input = sprint_pressed and not server_crouch_active
	if jump_pressed:
		jump_queued = true


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func replicate_state(
	server_position: Vector3,
	server_yaw: float,
	server_pitch: float,
	server_velocity: Vector3,
	server_grounded: bool = true,
	server_ads: bool = false,
	server_lean: float = 0.0,
	server_crouch: bool = false,
	server_hotbar_slot: int = 0
) -> void:
	if multiplayer.is_server():
		return
	target_position = server_position
	target_yaw = server_yaw
	target_pitch = server_pitch
	velocity = server_velocity
	server_is_on_floor = server_grounded
	# Preserve immediate local toggles; an in-flight snapshot may contain the old state.
	if peer_id != multiplayer.get_unique_id():
		set_ads_active(server_ads)
		set_lean_target(server_lean)
		set_crouch_active(server_crouch)
		hotbar.select_slot(server_hotbar_slot)

func switch_perspective() -> void:
	if camera.position.z == 0.0:
		camera.position.z = camera_offset
	else:
		camera.position.z = 0.0
	print("switched camera")
