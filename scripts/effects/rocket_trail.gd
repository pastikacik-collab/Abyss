class_name RocketTrail
extends GPUParticles3D
## The smoke a flying rocket leaves behind. It lives beside the rocket, not under it, so the smoke
## already in the air can fade out after the rocket is gone. While the rocket flies it follows its
## tail; its emission box is stretched along the flight path so a fast rocket leaves a line, not
## dots. Edit the look in scenes/effects/rocket_trail.tscn.

## Metres behind the rocket's centre where the smoke starts (its tail end).
@export var behind_distance: float = 1.1

var target: Node3D


## Untyped: the rocket may already be gone by the time the trail enters the tree.
func follow(rocket: Variant) -> void:
	if not is_instance_valid(rocket) or not (rocket as Node3D).is_inside_tree():
		stop()
		return
	target = rocket as Node3D
	target.tree_exiting.connect(stop, CONNECT_ONE_SHOT)
	snap_to_target()


func _process(_delta: float) -> void:
	if target != null:
		snap_to_target()


func snap_to_target() -> void:
	if not is_instance_valid(target) or not target.is_inside_tree():
		return
	var facing := target.global_basis.orthonormalized()
	global_transform = Transform3D(facing, target.global_position + facing.z * behind_distance)


## The rocket is gone: no new smoke; this node goes once the last puff has faded.
func stop() -> void:
	target = null
	emitting = false
	if is_inside_tree():
		get_tree().create_timer(lifetime + 0.2).timeout.connect(queue_free)
	else:
		queue_free.call_deferred()
