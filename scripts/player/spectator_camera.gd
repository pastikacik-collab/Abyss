class_name SpectatorCamera
extends Node3D
## Client only: after dying in Team Deathmatch, follows a living teammate from behind and above.
## Left click watches the next teammate, right click the previous one. Spectators (no team) can
## watch anyone. Needs no network traffic: every client already has every player's position.

signal target_changed(player_name: String)

const PIVOT_HEIGHT := 1.7
const ARM_LENGTH := 3.5
const ARM_PITCH_DEGREES := -15.0
const FOLLOW_SPEED := 12.0
## Pause before moving on when the watched teammate dies or leaves.
const RETARGET_DELAY_MSEC := 1000

var registry: PlayerRegistry
var spectator_team: int = Team.Id.NONE
var active := false
var target: CharacterBody3D
var retarget_at_msec := 0
var spring_arm: SpringArm3D
## Only exists while spectating. A Camera3D in the tree can be picked as the view whenever the
## current camera goes away, so an idle one would steal the view from a living player.
var camera: Camera3D


func _ready() -> void:
	spring_arm = SpringArm3D.new()
	spring_arm.name = "SpringArm"
	spring_arm.spring_length = ARM_LENGTH
	spring_arm.margin = 0.2
	spring_arm.rotation.x = deg_to_rad(ARM_PITCH_DEGREES)
	add_child(spring_arm)
	set_process(false)


## from_position: where the view starts (where the local player died) until a target is found.
func start(team_id: int, from_position: Vector3 = Vector3.ZERO) -> void:
	spectator_team = team_id
	active = true
	global_position = from_position + Vector3.UP * PIVOT_HEIGHT
	retarget_at_msec = 0
	if camera == null:
		camera = Camera3D.new()
		camera.name = "Camera"
		spring_arm.add_child(camera)
	camera.make_current()
	set_process(true)
	var targets := get_spectate_targets()
	set_target(targets[0] if not targets.is_empty() else null)


func stop() -> void:
	if not active:
		return
	active = false
	set_process(false)
	set_target(null)
	if camera != null:
		spring_arm.remove_child(camera)
		camera.free()
		camera = null


func get_spectate_targets() -> Array[CharacterBody3D]:
	var targets: Array[CharacterBody3D] = []
	if registry == null:
		return targets
	var own_peer_id := multiplayer.get_unique_id()
	for player in registry.get_players():
		var peer_id := int(player.get("peer_id"))
		if peer_id == own_peer_id or not PlayerRegistry.is_live_body(player):
			continue
		var state := player.get_node_or_null("State") as PlayerState
		if state != null and state.status == PlayerState.LifeStatus.ELIMINATED:
			continue
		var team_id := int(player.get("team_id"))
		if Team.is_playable(spectator_team) and team_id != spectator_team:
			continue
		targets.append(player)
	targets.sort_custom(
		func(a: CharacterBody3D, b: CharacterBody3D) -> bool:
			return int(a.get("peer_id")) < int(b.get("peer_id"))
	)
	return targets


## Moves to the next (step 1) or previous (step -1) target, wrapping around.
func cycle(step: int) -> void:
	var targets := get_spectate_targets()
	if targets.is_empty():
		set_target(null)
		return
	var index := targets.find(target)
	if index < 0:
		set_target(targets[0] if step >= 0 else targets.back())
	else:
		set_target(targets[posmod(index + step, targets.size())])


func set_target(new_target: CharacterBody3D) -> void:
	if is_instance_valid(target):
		spring_arm.remove_excluded_object(target.get_rid())
	target = new_target
	if is_instance_valid(target):
		spring_arm.add_excluded_object(target.get_rid())
		global_position = target.global_position + Vector3.UP * PIVOT_HEIGHT
		rotation.y = target.rotation.y
	target_changed.emit(str(target.get("player_name")) if is_instance_valid(target) else "")


func _process(delta: float) -> void:
	if not is_instance_valid(target) or not get_spectate_targets().has(target):
		if retarget_at_msec == 0:
			retarget_at_msec = Time.get_ticks_msec() + RETARGET_DELAY_MSEC
		elif Time.get_ticks_msec() >= retarget_at_msec:
			retarget_at_msec = 0
			cycle(1)
		return
	retarget_at_msec = 0
	var pivot := target.global_position + Vector3.UP * PIVOT_HEIGHT
	var weight := minf(delta * FOLLOW_SPEED, 1.0)
	global_position = global_position.lerp(pivot, weight)
	rotation.y = lerp_angle(rotation.y, target.rotation.y, weight)


func _unhandled_input(event: InputEvent) -> void:
	if not active or not event is InputEventMouseButton or not event.pressed:
		return
	var button := (event as InputEventMouseButton).button_index
	if button == MOUSE_BUTTON_LEFT:
		cycle(1)
		get_viewport().set_input_as_handled()
	elif button == MOUSE_BUTTON_RIGHT:
		cycle(-1)
		get_viewport().set_input_as_handled()
