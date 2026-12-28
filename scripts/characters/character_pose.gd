class_name CharacterPose
extends SkeletonModifier3D
## Runs after the animations: bends the spine so the head is where the eye is, turns the head along
## the view, and puts the hands on the held item. With no eye set the animations are left alone.
## It also plays what the hands do: drawing, reloading, throwing, bandaging, reaching out and
## swinging a knife. For most of these the item moves (see place_hands) and the arms follow it.

## ONE_HAND: a small item on the open palm. KNIFE: a handle gripped in the fist, blade forward.
enum Hold { NOTHING, ONE_HAND, TWO_HANDS, KNIFE }
## What the hands do, sent to every peer. Reloads have their own message.
enum HandAction { WIND_UP, LOWER, THROW, START_USE, STOP_USE, REACH, SLASH, STAB }

const SPINE_BONES: Array[StringName] = [&"Chest", &"Spine"]
const SPINE_PASSES := 3
## The eye, seen from the head bone.
const EYE_IN_HEAD := Vector3(0.0, 0.2, -0.2)
## Aiming a gun with a stock, the stock is at the right shoulder and the cheek on it: the right eye
## looks down the sights, so the head leans to the left of them, tilted over the gun. The neck takes
## back some of this shift: the face ends up about 0.06 m to the left.
const CHEEK_SHIFT := 0.11
const CHEEK_TILT_DEGREES := 18.0
## A two-handed hold turns the chest, which brings the front shoulder to the gun.
const TWO_HANDED_TWIST_DEGREES := -24.0
## From the wrist to the middle of the palm.
const PALM_LENGTH := 0.085
## Arms may stretch this much to stay on the gun when it is held at the edge of their reach.
const MAX_ARM_STRETCH := 1.35
const HOLD_BLEND_SPEED := 7.0
## Where hands go in a weapon mount's space (barrel along -Z): the grip, and the handguard for
## guns without a "support_hand" marker.
const GRIP_POINT := Vector3(0.0, 0.06, 0.0)
## A small item lies on top of the open hand.
const PALM_UNDER_ITEM := Vector3(0.0, -0.03, -0.01)
const DEFAULT_SUPPORT_POINT := Vector3(0.0, 0.2, -0.42)
const MAGAZINE_POINT := Vector3(-0.02, 0.0, -0.17)
const RELOAD_SECONDS := 2.0
## A gun rolls this far to show its magazine while reloading. The barrel keeps its direction.
const RELOAD_ROLL_DEGREES := 28.0
## Where an item comes up from when it is drawn, relative to where it is held.
const DRAW_OFFSET := Vector3(0.04, -0.42, 0.1)
const DRAW_PITCH_DEGREES := -50.0
## Seen from the eye: a grenade held up beside the head, ready to throw.
const WIND_UP_HANDS := Vector3(0.36, -0.2, -0.42)
const WIND_UP_SECONDS := 0.25
const PIN_SECONDS := 0.45
const THROW_SECONDS := 0.45
## Bandaging: the item goes round the other forearm, which is held across the chest.
const USE_CENTER := Vector3(-0.06, -0.33, -0.52)
const USE_RADIUS := 0.1
const USE_TURNS_PER_SECOND := 1.1
const USE_BLEND_SECONDS := 0.25
const BANDAGED_HAND := Vector3(0.16, -0.3, -0.54)
const REACH_SECONDS := 0.5
## Where a small item is held; lower, its owner wouldn't see it.
const SMALL_ITEM_HANDS := Vector3(0.27, -0.42, -0.52)
const REACH_POINT := Vector3(-0.06, -0.22, -0.72)
## Where a knife is held, seen from the eye: low on the right, the blade in view.
const KNIFE_HANDS := Vector3(0.2, -0.32, -0.4)
## Seen by everyone else a fighting stance: the elbow low by the side, the forearm up in front of
## the chest and the blade pointing up and forward (the knife drops its first-person tilt then:
## Knife.is_seen_first_person); the other hand is up in guard. Turn in degrees: pitch, yaw, roll.
const KNIFE_WORLD_HANDS := Vector3(0.52, -0.56, -0.24)
const KNIFE_WORLD_TURN := Vector3(40.0, -10.0, 0.0)
## The guard hand's palm, seen from the eye, and where its fingers and thumb point.
const KNIFE_GUARD_PALM := Vector3(-0.34, -0.5, -0.36)
const KNIFE_GUARD_FINGERS := Vector3(0.0, 0.8, -0.5)
const KNIFE_GUARD_THUMB := Vector3(0.2, 0.3, 1.0)
## Where the elbows point in the knife stance, seen from a level eye (the right one; the left
## is mirrored).
const KNIFE_ELBOW_POLE := Vector3(0.6, -1.0, -0.4)
## The right shoulder, seen from the eye. A swing seen by others keeps the hand within the
## straight arm's reach of it (about 0.84 m to the wrist), so a thrust straightens the arm
## instead of stretching it.
const KNIFE_WORLD_SHOULDER := Vector3(0.21, -0.465, 0.2)
const KNIFE_WORLD_REACH := 0.95
## Knife swings, as keys [fraction of the swing, hands offset from KNIFE_HANDS, turn in degrees
## (pitch, yaw, roll)], eased between. A slash draws back to the right and cuts across down to
## the left; a stab pulls back and thrusts at the middle of the view, the point kept above the fist
## so the owner sees it.
const SLASH_SECONDS := 0.4
const SLASH_KEYS := [
	[0.0, Vector3.ZERO, Vector3.ZERO],
	[0.25, Vector3(0.1, 0.1, 0.06), Vector3(10.0, -35.0, -40.0)],
	[0.55, Vector3(-0.3, -0.1, -0.12), Vector3(-15.0, 60.0, 35.0)],
	[1.0, Vector3.ZERO, Vector3.ZERO],
]
const STAB_SECONDS := 0.55
const STAB_KEYS := [
	[0.0, Vector3.ZERO, Vector3.ZERO],
	[0.3, Vector3(0.03, -0.03, 0.08), Vector3(12.0, 0.0, 0.0)],
	[0.5, Vector3(-0.07, 0.07, -0.22), Vector3(8.0, 25.0, 0.0)],
	[0.65, Vector3(-0.07, 0.07, -0.22), Vector3(8.0, 25.0, 0.0)],
	[1.0, Vector3.ZERO, Vector3.ZERO],
]

## The view; null leaves the animations alone (bots).
var eye: Node3D
## What the hands hold on to, and how.
var grip_mount: Node3D
var hold: Hold = Hold.NOTHING
var grip_point := GRIP_POINT
var support_point := DEFAULT_SUPPORT_POINT
## The held gun has a stock that goes to the shoulder; pistols are held out in front instead.
var is_shouldered: bool = false
## From 0, held at the hip, to 1, down the sights. Set by the player.
var aim: float = 0.0
## How far the chest must turn from the legs to face the view, radians.
var torso_yaw: float = 0.0
var reload_seconds: float = RELOAD_SECONDS
var reload_time_left: float = 0.0
## 1 when an item has only just been picked, 0 once it is up. Set by the player.
var draw_left: float = 0.0
var is_winding: bool = false
var wind_up: float = 0.0
var pin_time_left: float = 0.0
var throw_time_left: float = 0.0
var is_using: bool = false
var use_blend: float = 0.0
var use_time: float = 0.0
var reach_time_left: float = 0.0
## Seen through its own eyes (the owner's first-person camera). Set by the player.
var is_first_person: bool = false
var slash_time_left: float = 0.0
var stab_time_left: float = 0.0
var right_weight: float = 0.0
var left_weight: float = 0.0
var guard_weight: float = 0.0
## Skeleton space: a level view's turn (see get_level_turn), set each frame.
var level_basis := Basis.IDENTITY


## The item in hand. It may carry "grip_hand" and "support_hand" markers for the two hands.
func set_held(item: Node3D, mount: Node3D, new_hold: Hold) -> void:
	hold = new_hold
	reload_time_left = 0.0
	is_winding = false
	is_using = false
	slash_time_left = 0.0
	stab_time_left = 0.0
	if mount != null:
		grip_mount = mount
	grip_point = get_marker_point(item, ^"grip_hand", GRIP_POINT)
	support_point = get_marker_point(item, ^"support_hand", DEFAULT_SUPPORT_POINT)


static func get_marker_point(item: Node3D, marker_path: NodePath, fallback: Vector3) -> Vector3:
	var marker := item.get_node_or_null(marker_path) as Node3D if item != null else null
	return item.transform * marker.position if marker != null else fallback


func start_reload(seconds: float = RELOAD_SECONDS) -> void:
	reload_seconds = maxf(seconds, 0.1)
	reload_time_left = reload_seconds


func play_hand_action(action: HandAction) -> void:
	match action:
		HandAction.WIND_UP:
			set_winding(true)
		HandAction.LOWER:
			set_winding(false)
		HandAction.THROW:
			start_throw()
		HandAction.START_USE:
			is_using = true
		HandAction.STOP_USE:
			is_using = false
		HandAction.REACH:
			reach_time_left = REACH_SECONDS
		HandAction.SLASH:
			slash_time_left = SLASH_SECONDS
			stab_time_left = 0.0
		HandAction.STAB:
			stab_time_left = STAB_SECONDS
			slash_time_left = 0.0


## Pulls the pin and lifts the grenade, or lowers it again.
func set_winding(winding: bool) -> void:
	is_winding = winding
	pin_time_left = PIN_SECONDS if winding else 0.0


func start_throw() -> void:
	is_winding = false
	wind_up = 0.0
	throw_time_left = THROW_SECONDS


func is_throwing() -> bool:
	return throw_time_left > 0.0


## Death: the hands stop following the player, who is about to be freed.
func let_go(new_owner: Node3D) -> void:
	eye = freeze_in(new_owner, eye)
	grip_mount = freeze_in(new_owner, grip_mount)


static func freeze_in(new_owner: Node3D, node: Node3D) -> Node3D:
	if node == null or not node.is_inside_tree():
		return null
	var copy := Node3D.new()
	new_owner.add_child(copy)
	copy.global_transform = node.global_transform
	return copy


func _process(delta: float) -> void:
	reload_time_left = maxf(reload_time_left - delta, 0.0)
	pin_time_left = maxf(pin_time_left - delta, 0.0)
	throw_time_left = maxf(throw_time_left - delta, 0.0)
	reach_time_left = maxf(reach_time_left - delta, 0.0)
	slash_time_left = maxf(slash_time_left - delta, 0.0)
	stab_time_left = maxf(stab_time_left - delta, 0.0)
	wind_up = move_toward(wind_up, 1.0 if is_winding else 0.0, delta / WIND_UP_SECONDS)
	use_blend = move_toward(use_blend, 1.0 if is_using else 0.0, delta / USE_BLEND_SECONDS)
	use_time = use_time + delta if is_using else 0.0


## Where the hands hold the item, seen from the eye, given where they would be at rest. Turned only
## while the item can't be used, so a shot always leaves along the view.
func place_hands(rest: Vector3) -> Transform3D:
	var held_at := rest
	if hold == Hold.ONE_HAND:
		held_at = SMALL_ITEM_HANDS
	elif hold == Hold.KNIFE:
		held_at = KNIFE_HANDS if is_first_person else KNIFE_WORLD_HANDS
	var origin := held_at.lerp(WIND_UP_HANDS, smoothstep(0.0, 1.0, wind_up))
	if use_blend > 0.0:
		var angle := use_time * USE_TURNS_PER_SECOND * TAU
		var round_arm := USE_CENTER + Vector3(sin(angle * 0.23) * 0.05, cos(angle) * USE_RADIUS, sin(angle) * USE_RADIUS)
		origin = origin.lerp(round_arm, smoothstep(0.0, 1.0, use_blend))
	var turn := Basis.IDENTITY
	if hold == Hold.KNIFE and not is_first_person:
		turn = Basis.from_euler(KNIFE_WORLD_TURN * (PI / 180.0))
	if reload_time_left > 0.0:
		var done := 1.0 - reload_time_left / reload_seconds
		var amount := smoothstep(0.0, 0.15, done) * (1.0 - smoothstep(0.8, 0.95, done))
		turn = Basis(Vector3.FORWARD, deg_to_rad(RELOAD_ROLL_DEGREES) * amount)
		origin += Vector3(-0.04, 0.05, 0.03) * amount
	if draw_left > 0.0:
		var amount := smoothstep(0.0, 1.0, draw_left)
		turn = turn * Basis(Vector3.RIGHT, deg_to_rad(DRAW_PITCH_DEGREES) * amount)
		origin += DRAW_OFFSET * amount
	var swing := get_knife_swing()
	origin += swing.origin
	turn = swing.basis * turn
	if hold == Hold.KNIFE and not is_first_person:
		origin = KNIFE_WORLD_SHOULDER + (origin - KNIFE_WORLD_SHOULDER).limit_length(KNIFE_WORLD_REACH)
		# The stance stays in front of the chest whether the player looks up or down.
		var level := get_level_turn()
		origin = level * origin
		turn = level * turn
	return Transform3D(turn, origin)


## From a level view to the eye's: turns back how far the player looks up or down.
func get_level_turn() -> Basis:
	if eye == null:
		return Basis.IDENTITY
	return Basis(Vector3.RIGHT, -eye.transform.basis.get_euler().x)


## How far a knife swing has moved and turned the hands, seen from the eye; none between swings.
func get_knife_swing() -> Transform3D:
	if slash_time_left > 0.0:
		return sample_swing(SLASH_KEYS, 1.0 - slash_time_left / SLASH_SECONDS)
	if stab_time_left > 0.0:
		return sample_swing(STAB_KEYS, 1.0 - stab_time_left / STAB_SECONDS)
	return Transform3D.IDENTITY


static func sample_swing(keys: Array, done: float) -> Transform3D:
	for index in range(1, keys.size()):
		var to: Array = keys[index]
		if done > float(to[0]) and index < keys.size() - 1:
			continue
		var from: Array = keys[index - 1]
		var amount := smoothstep(float(from[0]), float(to[0]), done)
		var degrees := (from[2] as Vector3).lerp(to[2] as Vector3, amount)
		var turn := Basis.from_euler(Vector3(deg_to_rad(degrees.x), deg_to_rad(degrees.y), deg_to_rad(degrees.z)))
		return Transform3D(turn, (from[1] as Vector3).lerp(to[1] as Vector3, amount))
	return Transform3D.IDENTITY


func _process_modification_with_delta(delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or eye == null or not eye.is_inside_tree():
		return
	right_weight = move_toward(right_weight, 0.0 if hold == Hold.NOTHING else 1.0, HOLD_BLEND_SPEED * delta)
	left_weight = move_toward(left_weight, 1.0 if hold == Hold.TWO_HANDS else 0.0, HOLD_BLEND_SPEED * delta)
	var guarding := hold == Hold.KNIFE and not is_first_person
	guard_weight = move_toward(guard_weight, 1.0 if guarding else 0.0, HOLD_BLEND_SPEED * delta)
	var to_skeleton := skeleton.global_transform.affine_inverse()
	var view := (to_skeleton * eye.global_transform).orthonormalized()
	level_basis = view.basis * get_level_turn()
	bend_spine(skeleton, view)
	if grip_mount != null and right_weight > 0.0:
		var mount := to_skeleton * grip_mount.global_transform
		place_arms(skeleton, Transform3D(mount.basis.orthonormalized(), mount.origin))
	if guard_weight > 0.0:
		var level := Transform3D(level_basis, view.origin)
		reach(skeleton, "Left", level * KNIFE_GUARD_PALM, level.basis * KNIFE_GUARD_FINGERS, level.basis * KNIFE_GUARD_THUMB, guard_weight)
	play_hand_actions(skeleton, view)


func bend_spine(skeleton: Skeleton3D, view: Transform3D) -> void:
	var twist := torso_yaw + deg_to_rad(TWO_HANDED_TWIST_DEGREES) * left_weight
	for bone_name: StringName in [&"Spine", &"Chest"]:
		turn_bone(skeleton, skeleton.find_bone(bone_name), Quaternion(Vector3.UP, twist * 0.5))
	var head := skeleton.find_bone("Head")
	var cheek := smoothstep(0.0, 1.0, aim) if is_shouldered else 0.0
	var facing := view.basis * Basis(Vector3.FORWARD, deg_to_rad(CHEEK_TILT_DEGREES) * cheek)
	var wanted_head := view.origin - facing * (EYE_IN_HEAD + Vector3.RIGHT * CHEEK_SHIFT * cheek)
	for step in range(SPINE_PASSES):
		for bone_name in SPINE_BONES:
			var bone := skeleton.find_bone(bone_name)
			var pivot := skeleton.get_bone_global_pose(bone).origin
			var from := (skeleton.get_bone_global_pose(head).origin - pivot).normalized()
			var to := (wanted_head - pivot).normalized()
			turn_bone(skeleton, bone, Quaternion.IDENTITY.slerp(Quaternion(from, to), 0.6))
	var neck := skeleton.find_bone("Neck")
	aim_bone(skeleton, neck, view.basis, 0.5)
	aim_bone(skeleton, head, facing, 1.0)


func place_arms(skeleton: Skeleton3D, mount: Transform3D) -> void:
	# Hand bones: Y runs along the fingers, Z points where the thumb is.
	var right_fingers := mount.basis * Vector3(-0.12, -0.25, -1.0)
	var right_palm := mount * (PALM_UNDER_ITEM if hold == Hold.ONE_HAND else grip_point)
	if hold == Hold.ONE_HAND:
		right_fingers = mount.basis * Vector3(-0.3, 0.15, -1.0)
	# Under a small item the palm faces up, so the thumb points out to the side.
	var right_thumb := mount.basis.x if hold == Hold.ONE_HAND else mount.basis.y
	reach(skeleton, "Right", right_palm, right_fingers, right_thumb, right_weight)
	if left_weight <= 0.0:
		return
	var left_fingers := mount.basis * Vector3(0.55, 0.3, -0.8)
	var left_palm := mount * (get_support_point() + Vector3(-0.02, -0.03, 0.0))
	reach(skeleton, "Left", left_palm, left_fingers, mount.basis.y, left_weight)


## The front hand: on the handguard, or during a reload down to the magazine, away with it, back
## with a new one and up again.
func get_support_point() -> Vector3:
	if reload_time_left <= 0.0:
		return support_point
	# Below the grip for a pistol, in front of it for a rifle.
	var magazine := MAGAZINE_POINT + (grip_point - GRIP_POINT)
	var pouch := magazine + Vector3(-0.12, -0.32, 0.12)
	return follow([support_point, magazine, pouch, magazine, support_point], [0.0, 0.2, 0.45, 0.75, 1.0], 1.0 - reload_time_left / reload_seconds)


## A point moving smoothly from stop to stop; times go from 0 to 1.
static func follow(stops: Array[Vector3], times: Array[float], done: float) -> Vector3:
	for index in range(1, stops.size()):
		if done <= times[index]:
			return stops[index - 1].lerp(stops[index], smoothstep(times[index - 1], times[index], done))
	return stops[-1]


## Up over the first part of an action, down again over the last.
static func rise_and_fall(done: float, up_until: float, down_from: float) -> float:
	return smoothstep(0.0, up_until, done) * (1.0 - smoothstep(down_from, 1.0, done))


## What a hand does on its own, on top of holding the item. Points are seen from the eye.
func play_hand_actions(skeleton: Skeleton3D, view: Transform3D) -> void:
	if use_blend > 0.0:
		reach(skeleton, "Left", view * BANDAGED_HAND, view.basis * Vector3(1.0, 0.1, -0.15), view.basis.y, use_blend)
	if pin_time_left > 0.0:
		var done := 1.0 - pin_time_left / PIN_SECONDS
		var pin := follow([BANDAGED_HAND, WIND_UP_HANDS + Vector3(-0.1, 0.06, -0.06), Vector3(-0.25, -0.4, -0.4)], [0.0, 0.45, 1.0], done)
		reach(skeleton, "Left", view * pin, view.basis * Vector3(1.0, 0.3, -0.5), view.basis.y, rise_and_fall(done, 0.2, 0.7))
	if throw_time_left > 0.0:
		var done := 1.0 - throw_time_left / THROW_SECONDS
		var palm := follow([WIND_UP_HANDS + Vector3(0.0, 0.1, 0.14), Vector3(0.14, 0.02, -0.7), Vector3(-0.12, -0.5, -0.45)], [0.0, 0.35, 0.8], done)
		reach(skeleton, "Right", view * palm, view.basis * Vector3(-0.1, 0.4 - done, -1.0), view.basis * Vector3.LEFT, 1.0 - smoothstep(0.7, 1.0, done))
	if reach_time_left > 0.0:
		var done := 1.0 - reach_time_left / REACH_SECONDS
		reach(skeleton, "Left", view * REACH_POINT, view.basis * Vector3(0.1, -0.1, -1.0), view.basis.y, rise_and_fall(done, 0.4, 0.5))


## Two-bone reach: the wrist goes where it puts the palm on the point, the elbow stays low and out.
func reach(skeleton: Skeleton3D, side: String, palm: Vector3, fingers: Vector3, thumb: Vector3, weight: float) -> void:
	var upper := skeleton.find_bone(side + "UpperArm")
	var lower := skeleton.find_bone(side + "LowerArm")
	var hand := skeleton.find_bone(side + "Hand")
	var y := fingers.normalized()
	var x := y.cross(thumb).normalized()
	var wanted := Transform3D(Basis(x, y, x.cross(y)), palm - y * PALM_LENGTH)
	var target := skeleton.get_bone_global_pose(hand).orthonormalized().interpolate_with(wanted, smoothstep(0.0, 1.0, weight))
	var upper_pose := skeleton.get_bone_global_pose(upper)
	var lower_pose := skeleton.get_bone_global_pose(lower)
	var shoulder := upper_pose.origin
	var upper_length := skeleton.get_bone_rest(lower).origin.length()
	var lower_length := skeleton.get_bone_rest(hand).origin.length()
	var offset := target.origin - shoulder
	var distance := maxf(offset.length(), 0.12)
	var stretch := clampf(distance / ((upper_length + lower_length) * 0.99), 1.0, MAX_ARM_STRETCH)
	upper_length *= stretch
	lower_length *= stretch
	distance = minf(distance, upper_length + lower_length)
	var along := offset.normalized()
	var chest := skeleton.get_bone_global_pose(skeleton.find_bone("Chest")).basis
	var outward := -1.0 if side == "Left" else 1.0
	var pole := chest * Vector3(0.55 * outward, -1.0, 0.25)
	# In the knife stance the elbows point down and out to the sides, each its own way.
	pole = pole.lerp(level_basis * KNIFE_ELBOW_POLE * Vector3(outward, 1.0, 1.0), guard_weight)
	pole = (pole - along * pole.dot(along)).normalized()
	var cosine := (upper_length * upper_length + distance * distance - lower_length * lower_length) / (2.0 * upper_length * distance)
	var bend := acos(clampf(cosine, -1.0, 1.0))
	var elbow := shoulder + (along * cos(bend) + pole * sin(bend)) * upper_length
	var wrist := shoulder + along * distance
	var old_elbow := lower_pose.origin
	var old_wrist := skeleton.get_bone_global_pose(hand).origin
	var upper_turn := Quaternion((old_elbow - shoulder).normalized(), (elbow - shoulder).normalized())
	var lower_turn := Quaternion((old_wrist - old_elbow).normalized(), (wrist - elbow).normalized())
	skeleton.set_bone_global_pose(upper, Transform3D(Basis(upper_turn) * upper_pose.basis, shoulder))
	skeleton.set_bone_global_pose(lower, Transform3D(Basis(lower_turn) * lower_pose.basis, elbow))
	skeleton.set_bone_global_pose(hand, Transform3D(target.basis, wrist))


## Turns a bone about its own joint; the turn is in skeleton space.
static func turn_bone(skeleton: Skeleton3D, bone: int, turn: Quaternion) -> void:
	var pose := skeleton.get_bone_global_pose(bone)
	skeleton.set_bone_global_pose(bone, Transform3D(Basis(turn) * pose.basis, pose.origin))


## Faces an upright bone (one whose rest has no turn but Blender's forward) along a direction.
static func aim_bone(skeleton: Skeleton3D, bone: int, facing: Basis, amount: float) -> void:
	var pose := skeleton.get_bone_global_pose(bone)
	var wanted := (facing * skeleton.get_bone_global_rest(bone).basis).get_rotation_quaternion()
	var turned := pose.basis.get_rotation_quaternion().slerp(wanted, amount)
	skeleton.set_bone_global_pose(bone, Transform3D(Basis(turned), pose.origin))
