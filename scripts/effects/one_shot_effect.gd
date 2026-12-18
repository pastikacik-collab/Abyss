class_name OneShotEffect
extends Node3D
## Root of a one-shot effect scene: plays every GPUParticles3D child and every
## AudioStreamPlayer3D child (sound) once when it enters the tree, fades the optional flash light,
## then frees itself once the particles and sounds are done. Instance it anywhere (from code or
## by dropping the scene into a level); edit the particles in the scene itself.

## Free the effect once every particle has finished.
@export var auto_free: bool = true
## Extra seconds to keep the effect alive after the longest particle lifetime.
@export_range(0.0, 5.0, 0.05) var extra_lifetime: float = 0.2
## Optional light that flashes and fades out when the effect plays.
@export var flash_light: Light3D
@export_range(0.0, 5.0, 0.05) var flash_duration: float = 0.35


func _ready() -> void:
	play()


func play() -> void:
	for particles in get_particle_systems():
		particles.restart()
	for sound in find_children("*", "AudioStreamPlayer3D", true, false):
		Sounds.play(sound as AudioStreamPlayer3D)
	if flash_light != null:
		var tween := flash_light.create_tween()
		tween.tween_property(flash_light, "light_energy", 0.0, flash_duration)
	if auto_free:
		get_tree().create_timer(get_duration()).timeout.connect(queue_free)


func get_particle_systems() -> Array[GPUParticles3D]:
	var systems: Array[GPUParticles3D] = []
	for node in find_children("*", "GPUParticles3D", true, false):
		systems.append(node as GPUParticles3D)
	return systems


## Seconds until the last particle of the effect has died and its last sound has finished.
func get_duration() -> float:
	var longest := flash_duration if flash_light != null else 0.0
	longest = maxf(longest, Sounds.get_longest_length(self))
	for particles in get_particle_systems():
		longest = maxf(longest, particles.lifetime / maxf(particles.speed_scale, 0.01))
	return longest + extra_lifetime
