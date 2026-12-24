class_name CharacterRagdoll
extends PhysicalBoneSimulator3D
## Turns a dead body limp: a physics body for the hips and one per hitbox, joined like the skeleton. Every peer
## simulates its own, so two players may see a body lie a little differently; nothing depends on it.

## Falls against the map only: not against players, other bodies or itself.
const MAP_LAYER := 1
const FRICTION := 0.9
const ANGULAR_DAMP := 2.5
const LINEAR_DAMP := 0.15
## The hips carry everything but have no hitbox to take a shape from.
const HIPS_RADIUS := 0.15
## kg per bone; the ones not listed don't get a body and hang on their parent.
const MASSES: Dictionary[StringName, float] = {
	&"Hips": 14.0, &"Spine": 12.0, &"Chest": 18.0, &"Neck": 3.0, &"Head": 5.0,
	&"LeftUpperArm": 3.0, &"RightUpperArm": 3.0, &"LeftLowerArm": 2.5, &"RightLowerArm": 2.5,
	&"LeftUpperLeg": 9.0, &"RightUpperLeg": 9.0, &"LeftLowerLeg": 5.0, &"RightLowerLeg": 5.0,
	&"LeftFoot": 1.0, &"RightFoot": 1.0,
}
## Knees and elbows bend one way only: from, to, in degrees from the straight limb.
const HINGES: Dictionary[StringName, Vector2] = {
	&"LeftLowerLeg": Vector2(-5.0, 130.0), &"RightLowerLeg": Vector2(-5.0, 130.0),
	&"LeftLowerArm": Vector2(-130.0, 5.0), &"RightLowerArm": Vector2(-130.0, 5.0),
}
## The other joints: how far they swing and twist from the rest pose, in degrees.
const CONES: Dictionary[StringName, Vector2] = {
	&"Spine": Vector2(20.0, 15.0), &"Chest": Vector2(25.0, 20.0), &"Neck": Vector2(25.0, 20.0), &"Head": Vector2(25.0, 30.0),
	&"LeftUpperArm": Vector2(95.0, 40.0), &"RightUpperArm": Vector2(95.0, 40.0),
	&"LeftUpperLeg": Vector2(70.0, 25.0), &"RightUpperLeg": Vector2(70.0, 25.0),
	&"LeftFoot": Vector2(25.0, 5.0), &"RightFoot": Vector2(25.0, 5.0),
}


## Goes limp in the given pose (one transform per bone). Takes its shapes from the hitboxes, so they
## must still be there.
static func create(skeleton: Skeleton3D, pose: Array[Transform3D], velocity: Vector3, push: Vector3) -> CharacterRagdoll:
	var ragdoll := CharacterRagdoll.new()
	ragdoll.name = "Ragdoll"
	# Joints take their limits from the pose they are made in, so that has to be the rest pose.
	skeleton.reset_bone_poses()
	skeleton.add_child(ragdoll)
	var hips := CollisionShape3D.new()
	hips.shape = SphereShape3D.new()
	(hips.shape as SphereShape3D).radius = HIPS_RADIUS
	ragdoll.add_child(create_bone(skeleton, &"Hips", hips))
	for attachment: BoneAttachment3D in skeleton.find_children("*", "BoneAttachment3D", false, false):
		if MASSES.has(StringName(attachment.bone_name)):
			var hitbox_shape := attachment.get_child(0).get_child(0) as CollisionShape3D
			var shape := CollisionShape3D.new()
			shape.shape = hitbox_shape.shape
			shape.transform = hitbox_shape.transform
			ragdoll.add_child(create_bone(skeleton, StringName(attachment.bone_name), shape))
	for bone in range(skeleton.get_bone_count()):
		skeleton.set_bone_pose(bone, pose[bone])
	skeleton.force_update_all_bone_transforms()
	ragdoll.physical_bones_start_simulation()
	for bone: PhysicalBone3D in ragdoll.find_children("*", "PhysicalBone3D", false, false):
		bone.linear_velocity = velocity + push * (1.0 if bone.bone_name in ["Chest", "Neck", "Head"] else 0.4)
	return ragdoll


static func create_bone(skeleton: Skeleton3D, bone_name: StringName, shape: CollisionShape3D) -> PhysicalBone3D:
	var bone := PhysicalBone3D.new()
	bone.name = "Limp" + bone_name
	bone.bone_name = bone_name
	bone.transform = skeleton.get_bone_global_rest(skeleton.find_bone(bone_name))
	bone.mass = MASSES[bone_name]
	bone.friction = FRICTION
	bone.angular_damp = ANGULAR_DAMP
	bone.linear_damp = LINEAR_DAMP
	bone.collision_layer = 0
	bone.collision_mask = MAP_LAYER
	bone.add_child(shape)
	if HINGES.has(bone_name):
		# A hinge turns about its Z, and these limbs bend about the bone's X.
		bone.joint_type = PhysicalBone3D.JOINT_TYPE_HINGE
		bone.joint_offset = Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3.ZERO)
		bone.set("joint_constraints/angular_limit_enabled", true)
		bone.set("joint_constraints/angular_limit_lower", HINGES[bone_name].x)
		bone.set("joint_constraints/angular_limit_upper", HINGES[bone_name].y)
	elif CONES.has(bone_name):
		# A cone opens round its X, and bones run along Y.
		bone.joint_type = PhysicalBone3D.JOINT_TYPE_CONE
		bone.joint_offset = Transform3D(Basis(Vector3.BACK, PI / 2.0), Vector3.ZERO)
		bone.set("joint_constraints/swing_span", CONES[bone_name].x)
		bone.set("joint_constraints/twist_span", CONES[bone_name].y)
	return bone
