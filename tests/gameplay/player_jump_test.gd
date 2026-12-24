extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	var world_fixture_script: GDScript = load("res://tests/world_fixture.gd")
	var fixture: RefCounted = world_fixture_script.create(self, true)
	var player_controller_script: GDScript = load("res://scripts/player/player_controller.gd")
	var player_state_script: GDScript = load("res://scripts/player/player_state.gd")

	# Truth table for can_start_jump
	expect(player_controller_script.can_start_jump(true, true, true), "can jump when pressed, grounded, alive")
	expect(not player_controller_script.can_start_jump(false, true, true), "cannot jump when not pressed")
	expect(not player_controller_script.can_start_jump(true, false, true), "cannot jump when airborne")
	expect(not player_controller_script.can_start_jump(true, true, false), "cannot jump when not alive")
	expect(not player_controller_script.can_start_jump(false, false, false), "cannot jump when all false")

	# Sprint only while moving forward (W held).
	expect(player_controller_script.can_sprint_with(Vector2(0.0, -1.0)), "W sprints")
	expect(player_controller_script.can_sprint_with(Vector2(1.0, -1.0).limit_length(1.0)), "W with D still sprints")
	expect(not player_controller_script.can_sprint_with(Vector2(1.0, 0.0)), "no sprinting sideways")
	expect(not player_controller_script.can_sprint_with(Vector2(0.0, 1.0)), "no sprinting backwards")
	expect(not player_controller_script.can_sprint_with(Vector2.ZERO), "no sprinting standing still")
	expect(player_controller_script.is_sprint_speed(player_controller_script.SPRINT_SPEED), "sprint speed plays the sprint footsteps")
	expect(not player_controller_script.is_sprint_speed(player_controller_script.MOVE_SPEED), "walking plays the walk footsteps")

	# Full player node movement, jump, gravity, perspective, and RPC input validation
	await physics_frame

	fixture.players.spawn_player(0)
	var player: CharacterBody3D = fixture.players.get_player(0)
	expect(player != null, "player should spawn inside WorldFixture")
	player.position = Vector3(0.0, 0.05, 0.0)
	await physics_frame

	# Settle onto floor
	for i in range(4):
		player.simulate_server_movement(0.016)
	expect(player.is_on_floor(), "player should stand on test floor")

	# Jump while grounded and alive
	player.jump_queued = true
	player.simulate_server_movement(0.016)
	expect(player.velocity.y > 0.0, "jump should impart positive upward velocity")
	expect(not player.jump_queued, "jump_queued should clear after simulation step")
	var jump_height: float = player.JUMP_VELOCITY * player.JUMP_VELOCITY / (2.0 * player.GRAVITY)
	expect(jump_height < 0.75, "a jump is low (%.2f m)" % jump_height)
	expect(not player_controller_script.can_start_jump(true, true, true, false), "cannot jump during the cooldown")
	expect(player.next_jump_msec >= Time.get_ticks_msec() + int(player.JUMP_COOLDOWN * 1000.0) - 50, "a jump starts the cooldown")

	# Gravity pulls player down while airborne
	var vy_before: float = player.velocity.y
	player.simulate_server_movement(0.1)
	expect_near(player.velocity.y, vy_before - player.GRAVITY * 0.1, 0.01, "gravity should reduce vertical velocity")

	# Horizontal movement scaled to MOVE_SPEED and clamped to length 1
	player.move_input = Vector2(3.0, 0.0)
	player.rotation.y = 0.0
	player.velocity = Vector3.ZERO
	player.simulate_server_movement(0.016)
	expect(player.velocity.x > 0.0 and player.velocity.x < player.MOVE_SPEED, "a run takes a moment to get up to speed")
	for step in range(60):
		player.simulate_server_movement(0.016)
	expect_near(player.velocity.x, player.MOVE_SPEED, 0.01, "over-unit move_input should clamp to MOVE_SPEED")
	expect_near(player.velocity.z, 0.0, 0.01, "z velocity should stay 0 for +x input")

	player.move_input = Vector2.ZERO
	for step in range(12):
		player.simulate_server_movement(0.016)
	expect_near(player.velocity.x, 0.0, 0.01, "and stops within a fifth of a second")
	player.move_input = Vector2(3.0, 0.0)

	# Incapacitated player cannot move or jump
	player.state.status = player_state_script.LifeStatus.INCAPACITATED
	player.move_input = Vector2(1.0, 1.0)
	player.jump_queued = true
	player.simulate_server_movement(0.016)
	expect_near(player.velocity.x, 0.0, 0.001, "incapacitated player should have zero x velocity")
	expect_near(player.velocity.z, 0.0, 0.001, "incapacitated player should have zero z velocity")

	# Input from a downed player is ignored; it is accepted again once they're alive.
	player.last_input_received_msec = -1000
	player.submit_input(1, Vector2(1.0, 0.0), 0.0, 0.5, false)
	expect_eq(player.last_received_sequence, -1, "input from an incapacitated player is ignored")
	player.state.status = player_state_script.LifeStatus.ALIVE
	player.jump_queued = false

	# submit_input validation (OfflineMultiplayerPeer remote sender id == 0 matches peer_id == 0)
	player.last_input_received_msec = -1000
	player.submit_input(1, Vector2(2.0, 0.0), PI * 3.0, deg_to_rad(120.0), true)
	expect_eq(player.last_received_sequence, 1, "first valid input sequence should be accepted")
	expect_near(player.server_aim_pitch, player.MAX_AIM_PITCH, 0.001, "excessive pitch should clamp to MAX_AIM_PITCH")
	expect(player.move_input.length() <= 1.001, "submitted move_input should clamp to unit length")
	expect(player.jump_queued, "jump_pressed=true should queue jump")

	# Stale sequence ignored
	player.submit_input(1, Vector2(0.0, 1.0), 0.0, 0.0, false)
	expect_near(player.server_aim_pitch, player.MAX_AIM_PITCH, 0.001, "duplicate sequence should be ignored")

	# Non-finite input leaves rotation and aim pitch unchanged
	var prev_yaw: float = player.rotation.y
	var prev_pitch: float = player.server_aim_pitch
	player.last_input_received_msec = -1000
	player.submit_input(2, Vector2.ZERO, NAN, NAN, false)
	expect(is_finite(player.rotation.y) and is_finite(player.server_aim_pitch), "NaN input should not poison rotation or pitch")
	expect_near(player.rotation.y, prev_yaw, 0.001, "NaN yaw should preserve previous yaw")
	expect_near(player.server_aim_pitch, prev_pitch, 0.001, "NaN pitch should preserve previous pitch")

	# Camera perspective toggle
	expect_near(player.camera.position.z, 0.0, 0.001, "camera should start in first-person at z=0")
	player.switch_perspective()
	expect_near(player.camera.position.z, player.camera_offset, 0.001, "switch_perspective should move to third-person")
	player.switch_perspective()
	expect_near(player.camera.position.z, 0.0, 0.001, "second switch_perspective should return to z=0")

	# replicate_state ignores server calls
	player.target_position = Vector3.ZERO
	player.replicate_state(Vector3(10.0, 0.0, 0.0), 1.0, 0.2, Vector3.ONE)
	expect_vec3_near(player.target_position, Vector3.ZERO, 0.001, "server should ignore replicate_state")

	# Server _physics_process queued actions (fire, interact, reload) & _input headless guard
	fixture.players.spawn_player(1)
	var host_player: CharacterBody3D = fixture.players.get_player(1)
	fixture.match_director.start_match()
	fixture.match_director.register_player(1, 0)
	fixture.extraction_service.register_point("test_exit", host_player.global_position)
	host_player.interact_queued = true
	host_player.state_timer = host_player.STATE_SEND_INTERVAL
	host_player._physics_process(0.016)
	expect(not host_player.interact_queued, "server _physics_process consumes queued actions")
	expect(fixture.extraction_service.pending.has(1), "server interact_queued initiates extraction")
	host_player._input(InputEventKey.new())

	# Client-side _physics_process interpolation and replicate_state
	use_client_peer()
	host_player.replicate_state(Vector3(4.0, 0.0, 0.0), 0.5, 0.1, Vector3(1.0, 0.0, 0.0))
	expect_vec3_near(host_player.target_position, Vector3(4.0, 0.0, 0.0), 0.001, "client stores replicated position")
	host_player.peer_id = 99999 # remote peer path
	host_player._physics_process(0.05)
	expect(host_player.global_position.x > 0.0, "client interpolates remote player toward target_position")
	host_player.peer_id = get_multiplayer().get_unique_id() # local client path
	host_player.input_timer = host_player.INPUT_SEND_INTERVAL
	host_player.interact_queued = true
	host_player._physics_process(0.016)
	expect(not host_player.interact_queued, "client _physics_process dispatches queued inputs")
	use_server_peer()

	fixture.dispose()
	await test_slopes()
	return true


## The player walks up a 50° slope but not a 70° one, where they slide along instead.
func test_slopes() -> void:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	add_ramp(fixture, 50.0, -10.0)
	add_ramp(fixture, 70.0, 10.0)
	await physics_frame
	await physics_frame
	var gentle := climb_height(fixture, 1, -10.0)
	var steep := climb_height(fixture, 2, 10.0)
	expect(gentle > 2.0, "the player walks up a 50° slope (reached %.2f m)" % gentle)
	expect(steep < 0.6, "but not up a 70° wall (reached %.2f m)" % steep)
	fixture.dispose()


## A ramp rising away from z = 0 towards -z, 8 m long, at x.
func add_ramp(fixture: RefCounted, degrees: float, x: float) -> void:
	var angle := deg_to_rad(degrees)
	var half_length := 4.0
	var center := Vector3(x, half_length * sin(angle) - 0.1 * cos(angle), -1.0 - half_length * cos(angle))
	fixture.add_wall(center, Vector3(3.0, 0.2, half_length * 2.0), Vector3(angle, 0.0, 0.0))


## Walks a fresh player forward from (x, 0, 0) for 1.5 s and returns the highest point reached.
func climb_height(fixture: RefCounted, peer: int, x: float) -> float:
	fixture.players.spawn_player(peer)
	var player: CharacterBody3D = fixture.players.get_player(peer)
	player.global_position = Vector3(x, 0.05, 0.0)
	player.rotation.y = 0.0
	for step in range(4):
		player.simulate_server_movement(1.0 / 60.0)
	var highest := player.global_position.y
	player.move_input = Vector2(0.0, -1.0)
	for step in range(90):
		player.rotation.y = 0.0
		player.simulate_server_movement(1.0 / 60.0)
		highest = maxf(highest, player.global_position.y)
	return highest
