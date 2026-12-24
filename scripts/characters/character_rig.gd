class_name CharacterRig
extends Node3D
## A player's or bot's visible body: one skinned figure with hitboxes on its bones.
## The AnimationTree moves the legs from how the body travels; CharacterPose then bends the upper
## body to the view and puts the hands on the held item. The body never moves the view.

const SKELETON_PATH := ^"Model/Rig/Skeleton3D"
## Seconds⁻¹: how fast the legs follow a change of speed or direction.
const MOTION_SMOOTHING := 14.0
const AIR_BLEND_SPEED := 7.0
## Standing still, the legs stay put until the view has turned this far away, then step round.
const TURN_START_DEGREES := 50.0
const TURN_STOP_DEGREES := 4.0
const TURN_SPEED_DEGREES := 300.0
## The sidestep shown while turning on the spot, in m/s.
const TURN_STEP_SPEED := 2.2
const MOVING_SPEED := 0.4
## How far leaning shifts the whole body sideways; the spine does the rest.
const LEAN_SHIFT := 0.16
## A shorter hop than this, or landing on the run, doesn't bend the knees.
const LANDING_AIR_SECONDS := 0.25
const LANDING_MAX_SPEED := 2.5
## How long a dead body lies around.
const FALLEN_SECONDS := 45.0
const KILL_PUSH_SPEED := 2.5

## Smoothed ground velocity as the legs see it: x to the right, y forward, m/s.
var motion := Vector2.ZERO
var air_blend: float = 0.0
## Which way the legs face, in the world.
var legs_yaw: float = 0.0
var is_turning: bool = false
var air_seconds: float = 0.0
## Dead: lying on its own, no longer part of the player or bot it belonged to.
var is_fallen: bool = false
var fallen_seconds: float = FALLEN_SECONDS


func get_skeleton() -> Skeleton3D:
	return get_node(SKELETON_PATH) as Skeleton3D


func get_pose() -> CharacterPose:
	return get_skeleton().get_node(^"CharacterPose") as CharacterPose


func get_mesh(mesh_name: StringName) -> MeshInstance3D:
	return get_skeleton().get_node(NodePath(mesh_name)) as MeshInstance3D


func get_animation_tree() -> AnimationTree:
	return $AnimationTree as AnimationTree


func _ready() -> void:
	legs_yaw = global_rotation.y
	get_animation_tree().active = true


## Colours the skin; the eyes keep their own material.
func paint(color: Color) -> void:
	var skin := StandardMaterial3D.new()
	skin.albedo_color = color
	skin.roughness = 0.6
	for mesh_name: StringName in [&"BodyMesh", &"HeadMesh"]:
		var instance := get_mesh(mesh_name)
		for surface in range(instance.mesh.get_surface_count()):
			if instance.mesh.surface_get_material(surface).resource_name == "Skin":
				instance.set_surface_override_material(surface, skin)


func show_armor(has_vest: bool, has_helmet: bool) -> void:
	get_mesh(&"Vest").visible = has_vest
	get_mesh(&"Helmet").visible = has_helmet


## Through its own eyes a body doesn't see its head, only the head's shadow.
func set_head_hidden(is_hidden: bool) -> void:
	var casting := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if is_hidden
		else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	get_mesh(&"HeadMesh").cast_shadow = casting
	get_mesh(&"Helmet").cast_shadow = casting


## Every physics frame. velocity is in the world; facing_yaw is where the player looks; crouch goes
## from 0 to 1 and lean from -1 to 1.
func move_legs(delta: float, velocity: Vector3, facing_yaw: float, is_grounded: bool, crouch: float = 0.0, lean: float = 0.0) -> void:
	if is_fallen:
		return
	var speed := Vector2(velocity.x, velocity.z).length()
	turn_legs(delta, facing_yaw, speed > MOVING_SPEED)
	var local := velocity.rotated(Vector3.UP, -legs_yaw)
	var wanted := Vector2(local.x, -local.z)
	if is_turning:
		wanted = Vector2(-signf(angle_difference(legs_yaw, facing_yaw)) * TURN_STEP_SPEED, 0.0)
	motion = motion.lerp(wanted, 1.0 - exp(-MOTION_SMOOTHING * delta))
	update_landing(delta, is_grounded, speed)
	air_blend = move_toward(air_blend, 0.0 if is_grounded else 1.0, AIR_BLEND_SPEED * delta)
	var tree := get_animation_tree()
	tree.set("parameters/stand/blend_position", motion)
	tree.set("parameters/crouch/blend_position", motion)
	tree.set("parameters/crouch_blend/blend_amount", smoothstep(0.0, 1.0, crouch))
	tree.set("parameters/air/blend_position", velocity.y)
	tree.set("parameters/air_blend/blend_amount", smoothstep(0.0, 1.0, air_blend))
	rotation.y = angle_difference(facing_yaw, legs_yaw)
	position = Vector3(lean * LEAN_SHIFT, 0.0, 0.0)
	get_pose().torso_yaw = -rotation.y


func update_landing(delta: float, is_grounded: bool, speed: float) -> void:
	if not is_grounded:
		air_seconds += delta
		return
	if air_seconds > LANDING_AIR_SECONDS and speed < LANDING_MAX_SPEED:
		play_once(&"land")
	air_seconds = 0.0


## A bot's attack.
func punch() -> void:
	play_once(&"punch")


func play_once(action: StringName) -> void:
	get_animation_tree().set("parameters/%s/request" % action, AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)


## The owner died: the body leaves it, goes limp and lies there for fallen_seconds. It moves to
## new_parent because the player or bot itself is freed almost at once. push is the extra speed the
## last hit gives it, in m/s.
func fall_down(new_parent: Node, velocity: Vector3 = Vector3.ZERO, push: Vector3 = Vector3.ZERO) -> void:
	if is_fallen or new_parent == null or not is_inside_tree():
		return
	is_fallen = true
	get_pose().let_go(self)
	reparent(new_parent)
	set_head_hidden(false)
	get_tree().create_timer(fallen_seconds).timeout.connect(queue_free)
	# Only here does the skeleton have its final pose, with the body bent to the view.
	get_skeleton().skeleton_updated.connect(go_limp.bind(velocity, push), CONNECT_ONE_SHOT)


## Away from whoever did it; with nobody to blame the body just tips over backwards.
static func get_push(killer: Node3D, victim: Node3D) -> Vector3:
	var away := victim.global_basis.z
	if killer != null and killer != victim:
		away = victim.global_position - killer.global_position
	away.y = 0.0
	return away.normalized() * KILL_PUSH_SPEED


func go_limp(velocity: Vector3, push: Vector3) -> void:
	var skeleton := get_skeleton()
	var final_pose: Array[Transform3D] = []
	for bone in range(skeleton.get_bone_count()):
		final_pose.append(skeleton.get_bone_pose(bone))
	start_ragdoll.call_deferred(final_pose, velocity, push)


func start_ragdoll(final_pose: Array[Transform3D], velocity: Vector3, push: Vector3) -> void:
	get_animation_tree().active = false
	get_pose().active = false
	CharacterRagdoll.create(get_skeleton(), final_pose, velocity, push)
	for area in find_children("*", "Area3D", true, false):
		area.queue_free()


func turn_legs(delta: float, facing_yaw: float, is_moving: bool) -> void:
	var off := absf(angle_difference(legs_yaw, facing_yaw))
	if is_moving:
		is_turning = false
	elif off > deg_to_rad(TURN_START_DEGREES):
		is_turning = true
	elif off < deg_to_rad(TURN_STOP_DEGREES):
		is_turning = false
	if is_moving or is_turning:
		legs_yaw = rotate_toward(legs_yaw, facing_yaw, deg_to_rad(TURN_SPEED_DEGREES) * (2.0 if is_moving else 1.0) * delta)
	# The waist only twists so far, however fast the view spins.
	var twist := angle_difference(facing_yaw, legs_yaw)
	legs_yaw = facing_yaw + clampf(twist, -deg_to_rad(80.0), deg_to_rad(80.0))


## After a spawn or teleport: legs under the body at once.
func snap_legs(facing_yaw: float) -> void:
	legs_yaw = facing_yaw
	motion = Vector2.ZERO
	is_turning = false
