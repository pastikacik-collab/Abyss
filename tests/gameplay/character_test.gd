extends "res://tests/test_case.gd"
## The rigged body: hitboxes that follow the bones, the head and hands meeting the view, the actions.

## How far the model's eyes are from the middle of the face.
const RIGHT_EYE_OFFSET := 0.065
const LIMBS: Array[String] = ["left_arm", "right_arm", "left_leg", "right_leg"]

var fixture: RefCounted
var next_peer := 10


func run_tests() -> Variant:
	fixture = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	await physics_frame
	await test_every_part_has_hitboxes()
	await test_hitboxes_follow_the_animation()
	await test_limb_hits()
	await test_body_meets_the_view()
	await test_aiming_pose()
	await test_view_is_steady()
	await test_turning_on_the_spot()
	await test_jump_and_landing()
	await test_reload_and_draw()
	await test_grenade_actions()
	await test_bandaging_and_reaching()
	await test_death()
	await test_bot_punches_and_falls()
	fixture.dispose()
	return true


func spawn(position: Vector3 = Vector3.ZERO) -> CharacterBody3D:
	next_peer += 1
	fixture.players.spawn_player(next_peer)
	var player: CharacterBody3D = fixture.players.get_player(next_peer)
	player.global_position = position
	player.server_aim_yaw = 0.0
	player.rotation.y = 0.0
	await physics_frame
	return player


func settle(frames: int = 50) -> void:
	for frame in range(frames):
		await physics_frame
	await process_frame


func hitbox_center(player: Node, hitbox_name: String) -> Vector3:
	return (player.find_child(hitbox_name, true, false).get_child(0) as Node3D).global_position


func test_every_part_has_hitboxes() -> void:
	var player := await spawn()
	var parts: Dictionary = {}
	for node in player.find_children("*", "Area3D", true, false):
		expect(node.is_in_group("player_hitboxes"), "%s is a hitbox" % node.name)
		expect(node.get_parent() is BoneAttachment3D, "%s hangs on a bone" % node.name)
		parts[CombatService.get_hitbox_body_part(node)] = true
	for part_name in HealthComponent.BODY_PART_NAMES:
		expect(parts.has(part_name), "the %s can be hit" % part_name)
	expect_eq(parts.size(), HealthComponent.BODY_PART_NAMES.size(), "and nothing else")
	await settle(10)
	expect(hitbox_center(player, "LeftLegHitbox").x < player.global_position.x, "the left leg is on the left, facing -Z")
	expect(hitbox_center(player, "RightLegHitbox").x > player.global_position.x, "and the right leg on the right")
	player.free()


## Running, a shin swings back and forth; its hitbox has to go with it.
func test_hitboxes_follow_the_animation() -> void:
	var player := await spawn()
	var skeleton: Skeleton3D = (player.body as CharacterRig).get_skeleton()
	var lowest := INF
	var highest := -INF
	var worst := 0.0
	player.set_physics_process(false)
	for frame in range(60):
		player.body.move_legs(1.0 / 60.0, Vector3(0.0, 0.0, -6.0), 0.0, true)
		await process_frame
		var foot := hitbox_center(player, "LeftFootHitbox").z - player.global_position.z
		lowest = minf(lowest, foot)
		highest = maxf(highest, foot)
		var attachment := player.find_child("LeftFootBone", true, false) as BoneAttachment3D
		var area := attachment.get_child(0) as Area3D
		worst = maxf(worst, area.global_position.distance_to(attachment.global_position))
	expect(highest - lowest > 0.5, "running swings the foot hitbox %.2f m" % (highest - lowest))
	expect(worst < 0.001, "and it stays on its bone")
	expect(skeleton.get_bone_count() == 17, "on a full skeleton")
	player.free()


func test_limb_hits() -> void:
	fixture.match_director.start_match()
	for limb in LIMBS:
		var player := await spawn(Vector3(5.0, 0.0, 0.0))
		var health := player.get_node("Health") as HealthComponent
		var hitboxes := player.find_children("*", "Area3D", true, false).filter(
			func(node: Node) -> bool: return CombatService.get_hitbox_body_part(node) == limb)
		expect(hitboxes.size() >= 2, "the %s bends, so it has more than one hitbox" % limb)
		expect(fixture.combat_service.apply_hitbox_damage(hitboxes[0], 8.0), "a hit on the %s counts" % limb)
		var expected := health.body_part_maximums.duplicate()
		expected[limb] -= 6.0
		expect_eq(health.body_part_health, expected, "and hurts only the %s, at 75%%" % limb)
		player.free()


## Wherever the player looks, crouched or leaning, other players must see (and hit) the head where
## the shots come from, and the hands on the gun.
func test_body_meets_the_view() -> void:
	var player := await spawn()
	var rig: CharacterRig = player.body
	var skeleton := rig.get_skeleton()
	# The hands take a moment to come up to the gun.
	await settle(20)
	for pitch: float in [0.0, player.MAX_AIM_PITCH, player.MIN_AIM_PITCH]:
		for crouched: bool in [false, true]:
			for lean: float in [0.0, -1.0, 1.0]:
				for aiming: bool in [false, true]:
					player.server_aim_pitch = pitch
					player.set_crouch_active(crouched)
					player.set_lean_target(lean)
					player.set_ads_active(aiming)
					player.ads_blend_value = 1.0 if aiming else 0.0
					player.lean_blend_value = lean
					player.crouch_blend_value = 1.0 if crouched else 0.0
					await settle(3)
					var pose_name := "pitch %d%s lean %d%s" % [roundi(rad_to_deg(pitch)), " crouched" if crouched else "", int(lean), " aiming" if aiming else ""]
					var head := (skeleton.get_node("HeadBone") as Node3D).global_transform
					var eye: Vector3 = player.get_eye_position()
					# The head bone's own axes are turned; its rest pose says how.
					var facing := head.basis * skeleton.get_bone_global_rest(skeleton.find_bone("Head")).basis.inverse()
					var eye_gap := (head.origin + facing * CharacterPose.EYE_IN_HEAD).distance_to(eye)
					expect(eye_gap < 0.2, "the head is where the eye is: %s (off by %.2f m)" % [pose_name, eye_gap])
					var mount := (player.get_node("View/Hands/GripMount") as Node3D).global_transform
					var pose: CharacterPose = rig.get_pose()
					for side: String in ["Right", "Left"]:
						var elbow := (skeleton.get_node(side + "LowerArmBone") as Node3D).global_position
						var point := mount * (CharacterPose.GRIP_POINT if side == "Right" else pose.support_point)
						expect(elbow.distance_to(point) < 0.72, "the %s hand reaches the gun: %s" % [side.to_lower(), pose_name])
	player.free()


## Aiming a gun with a stock, the face is beside it with the cheek down; a pistol is held out in
## front of the face instead, with bent arms. Either way the sights are on the centre of the view.
func test_aiming_pose() -> void:
	var player := await spawn()
	var equipment := player.get_node("Equipment") as EquipmentController
	var inventory := player.get_node("Inventory") as ItemContainer
	var skeleton: Skeleton3D = player.body.get_skeleton()
	for item_id: String in ["rifle_ar15", "rifle_ak74m", "smg_mp5sd", "launcher_rpg7", "pistol_makarov", "pistol_glock17"]:
		var is_pistol := item_id.begins_with("pistol")
		var slot := 2 if is_pistol else 0
		inventory.set_slot(slot, item_id)
		inventory.select_slot(slot)
		await settle(20)
		var item := equipment.get_current()
		expect(item != null and item.item.id == item_id, "%s is in hand" % item_id)
		if item == null:
			continue
		for aiming: bool in [false, true]:
			player.set_ads_active(aiming)
			await settle(60)
			var to_view: Transform3D = player.view.global_transform.affine_inverse()
			var head := (skeleton.get_node("HeadBone") as Node3D).global_transform
			var facing := head.basis * skeleton.get_bone_global_rest(skeleton.find_bone("Head")).basis.inverse()
			var face := to_view * (head.origin + facing * CharacterPose.EYE_IN_HEAD)
			if aiming and not is_pistol:
				expect_near(face.x + RIGHT_EYE_OFFSET, 0.0, 0.03, "aiming the %s, the right eye is behind the sights" % item_id)
			else:
				expect(absf(face.x) < 0.05, "the head is straight behind the view with the %s (%.2f)" % [item_id, face.x])
			if is_pistol:
				var grip := to_view * (item.get_node("grip_hand") as Node3D).global_position
				expect(grip.z > -0.56 and grip.z < -0.4, "the %s is held close (%.2f m)" % [item_id, -grip.z])
		var sight := to_local_view(player, item.get_node("front_sight") as Node3D)
		expect(Vector2(sight.x, sight.y).length() < 0.005, "the %s's front sight is on the centre of the view" % item_id)
		player.set_ads_active(false)
	player.free()


func to_local_view(player: Node3D, node: Node3D) -> Vector3:
	return (player.get("view") as Node3D).global_transform.affine_inverse() * node.global_position


## The eye depends on aim, crouch and lean, never on what the body's animation is doing.
func test_view_is_steady() -> void:
	var player := await spawn()
	player.set_physics_process(false)
	var before: Transform3D = player.view.transform
	for frame in range(20):
		player.body.move_legs(1.0 / 60.0, Vector3(3.0, 0.0, -6.0), 0.0, true)
		await process_frame
	expect(player.view.transform.is_equal_approx(before), "running does not shake the view")
	for pitch: float in [-1.0, 0.0, 1.0]:
		player.set_view_pitch(pitch)
		expect_near(player.view.rotation.x, pitch, 0.001, "the view turns exactly as far as the aim")
		expect(Vector2(player.view.position.x, player.view.position.z).length() < 0.45, "and the eye stays over the body")
	player.free()


func test_turning_on_the_spot() -> void:
	var player := await spawn()
	var rig: CharacterRig = player.body
	player.apply_requested_aim(deg_to_rad(30.0), 0.0)
	await settle(20)
	expect_near(rad_to_deg(rig.legs_yaw), 0.0, 0.5, "a small turn leaves the feet where they are")
	player.apply_requested_aim(deg_to_rad(90.0), 0.0)
	await settle(60)
	expect_near(rad_to_deg(rig.legs_yaw), 90.0, 6.0, "a bigger one brings the legs round")
	player.free()


func bone_position(rig: CharacterRig, bone_name: String) -> Vector3:
	return rig.to_local((rig.get_skeleton().get_node(bone_name + "Bone") as Node3D).global_position)


func palm_position(player: CharacterBody3D, side: String) -> Vector3:
	var skeleton: Skeleton3D = (player.body as CharacterRig).get_skeleton()
	var forearm := skeleton.get_node(side + "LowerArmBone") as Node3D
	# The wrist: the forearm bone runs along its own Y.
	return player.view.to_local(forearm.global_transform * skeleton.get_bone_rest(skeleton.find_bone(side + "Hand")).origin)


func test_jump_and_landing() -> void:
	var player := await spawn()
	var rig: CharacterRig = player.body
	await settle(20)
	var standing := bone_position(rig, "LeftFoot").y
	player.set_physics_process(false)
	for frame in range(20):
		rig.move_legs(1.0 / 60.0, Vector3(0.0, 4.0, 0.0), 0.0, false)
		await process_frame
	expect(bone_position(rig, "LeftFoot").y > standing + 0.15, "jumping pulls the feet up")
	var knee := bone_position(rig, "LeftLowerLeg").y
	for frame in range(20):
		rig.move_legs(1.0 / 60.0, Vector3(0.0, -4.0, 0.0), 0.0, false)
		await process_frame
	expect(bone_position(rig, "LeftLowerLeg").y < knee - 0.1, "falling reaches for the ground")
	rig.move_legs(1.0 / 60.0, Vector3.ZERO, 0.0, true)
	await process_frame
	expect(rig.get_animation_tree().get("parameters/land/active"), "coming down bends the knees")
	player.free()
	var runner := await spawn()
	runner.set_physics_process(false)
	runner.body.air_seconds = 1.0
	runner.body.move_legs(1.0 / 60.0, Vector3(0.0, 0.0, -6.0), 0.0, true)
	await process_frame
	expect(not runner.body.get_animation_tree().get("parameters/land/active"), "but not on the run")
	runner.free()


func test_reload_and_draw() -> void:
	var player := await spawn()
	await settle(30)
	var pose: CharacterPose = player.body.get_pose()
	var hand := palm_position(player, "Left")
	player.play_reload_animation(1.0)
	await create_timer(0.45).timeout
	await settle(1)
	expect(palm_position(player, "Left").distance_to(hand) > 0.2, "reloading, the front hand leaves the gun")
	expect(player.hands.basis.z.angle_to(Vector3.BACK) < 0.001, "and the gun rolls without turning its barrel")
	await create_timer(0.7).timeout
	await settle(2)
	expect(player.hands.basis.is_equal_approx(Basis.IDENTITY), "then it is level again")
	expect_near(pose.reload_time_left, 0.0, 0.001, "the reload takes as long as the gun's")
	player.free()
	var rest := Vector3(0.2, -0.5, -0.3)
	var stand_in := CharacterPose.new()
	stand_in.draw_left = 1.0
	expect(stand_in.place_hands(rest).origin.y < rest.y - 0.3, "a drawn item comes up from below")
	stand_in.draw_left = 0.0
	expect(stand_in.place_hands(rest).is_equal_approx(Transform3D(Basis.IDENTITY, rest)), "and ends exactly where it is held")
	stand_in.free()


func test_grenade_actions() -> void:
	var player := await spawn()
	player.get_node("Inventory").select_slot(ItemContainer.QUICK_SLOT_BASE)
	player.equipment.finish_switch()
	await settle(30)
	var grenade := player.equipment.current as GrenadeThrower
	expect(grenade != null, "a grenade is in hand")
	var pose: CharacterPose = player.body.get_pose()
	var held := palm_position(player, "Right").y
	expect(grenade.server_wind_up(), "right click pulls the pin")
	expect(pose.is_winding, "and the arm winds up")
	await create_timer(0.35).timeout
	await settle(1)
	expect(palm_position(player, "Right").y > held + 0.1, "the hand goes up")
	expect(grenade.server_throw(0.0, 0.0), "letting go throws")
	expect(pose.is_throwing() and not pose.is_winding, "and the arm swings")
	await settle(1)
	expect(not player.hand_mount.visible, "the thrown grenade is no longer in hand")
	await create_timer(CharacterPose.THROW_SECONDS).timeout
	await settle(1)
	expect(player.hand_mount.visible, "the next one comes up after the throw")
	player.free()


func test_bandaging_and_reaching() -> void:
	var player := await spawn()
	await settle(20)
	var pose: CharacterPose = player.body.get_pose()
	player.show_hand_action(CharacterPose.HandAction.REACH)
	await create_timer(0.22).timeout
	await settle(1)
	expect(palm_position(player, "Left").z < -0.5, "picking something up, the left hand reaches out")
	player.show_hand_action(CharacterPose.HandAction.START_USE)
	await create_timer(0.4).timeout
	var lowest := INF
	var highest := -INF
	for frame in range(60):
		await physics_frame
		lowest = minf(lowest, player.hands.position.y)
		highest = maxf(highest, player.hands.position.y)
	expect(highest - lowest > 0.15, "bandaging goes round and round the arm")
	player.show_hand_action(CharacterPose.HandAction.STOP_USE)
	await create_timer(0.4).timeout
	expect_near(pose.use_blend, 0.0, 0.001, "and stops")
	player.free()


## The body outlives the player it belonged to, falls limp away from the killer, can't be hit and cleans itself up.
func test_death() -> void:
	var player := await spawn(Vector3(8.0, 0.0, 0.0))
	var killer := await spawn(Vector3(4.0, 0.0, 0.0))
	var rig: CharacterRig = player.body
	await settle(10)
	# What PlayerRegistry.eliminate_player does with the player.
	fixture.players.mark_despawning(player)
	expect_eq(rig.fallen_seconds, 45.0, "a body lies around for 45 seconds")
	rig.fallen_seconds = 3.0
	player.death_push = CharacterRig.get_push(killer, player)
	expect(player.death_push.x > 1.0, "the hit pushes away from the killer")
	player.disable_after_elimination()
	player.queue_free()
	expect(rig.is_fallen and rig.get_parent() == fixture.world, "the body stays in the world")
	await create_timer(1.8).timeout
	expect(not is_instance_valid(player), "the player is gone")
	expect(is_instance_valid(rig), "the body is still there")
	if is_instance_valid(rig):
		expect(bone_position(rig, "Head").y < 0.6 and bone_position(rig, "Chest").y < 0.6, "lying down")
		expect(bone_position(rig, "Chest").y > 0.0, "on the ground, not in it")
		expect(bone_position(rig, "Chest").x > 0.3, "where the hit sent it")
		var hips := rig.to_local((rig.get_skeleton().get_node("Ragdoll/LimpHips") as Node3D).global_position)
		expect(hips.distance_to(bone_position(rig, "Chest")) < 0.45, "in one piece")
		expect_eq(rig.find_children("*", "Area3D", true, false).size(), 0, "and can't be hit")
		await create_timer(1.5).timeout
		expect(not is_instance_valid(rig), "after a while it disappears")
	killer.free()


func test_bot_punches_and_falls() -> void:
	var bots: BotDirector = fixture.bots
	var bot_id := bots._spawn_bot_at(Vector3(-8.0, 0.0, 0.0), false)
	var bot: CharacterBody3D = bots.bots.get(bot_id)
	expect(bot != null, "a bot is there")
	if bot == null:
		return
	var rig := bot.get_node("Body") as CharacterRig
	await settle(5)
	bot.show_punch()
	await settle(6)
	expect(rig.get_animation_tree().get("parameters/punch/active"), "a bot's attack is a punch")
	bot.fall_down()
	bots.remove_bot(bot_id)
	await settle(3)
	expect(is_instance_valid(rig) and rig.is_fallen, "a dead bot's body stays behind too")
	if is_instance_valid(rig):
		rig.free()
