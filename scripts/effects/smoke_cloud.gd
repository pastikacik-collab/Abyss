class_name SmokeCloud
extends Node3D
## A lasting smoke screen: its particles pour out for `duration` seconds, then stop and drift away
## before the node frees itself. Follows `follow_target` (the grenade) while it exists.

## Every live cloud is in this group, so a new round can clear the last round's smoke.
const GROUP := &"smoke_clouds"

## Seconds the smoke keeps pouring out.
@export_range(0.5, 120.0, 0.5) var duration: float = 20.0
## Node the emitter stays on, e.g. a rolling grenade. Optional.
@export var follow_target: Node3D

var stopped: bool = false


func _ready() -> void:
	add_to_group(GROUP)
	for particles in get_particle_systems():
		particles.emitting = true
	get_tree().create_timer(duration).timeout.connect(stop)


func _process(_delta: float) -> void:
	# The grenade leaves the tree a frame before it is freed when the server despawns it.
	if not stopped and is_instance_valid(follow_target) and follow_target.is_inside_tree():
		global_position = follow_target.global_position


## Stops new smoke; the cloud already out fades on its own, then the node frees itself.
func stop() -> void:
	if stopped:
		return
	stopped = true
	var longest := 0.0
	for particles in get_particle_systems():
		particles.emitting = false
		longest = maxf(longest, particles.lifetime)
	get_tree().create_timer(longest + 0.2).timeout.connect(queue_free)


func get_particle_systems() -> Array[GPUParticles3D]:
	var systems: Array[GPUParticles3D] = []
	for node in find_children("*", "GPUParticles3D", true, false):
		systems.append(node as GPUParticles3D)
	return systems
