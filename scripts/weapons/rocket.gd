class_name Rocket
extends Grenade
## A launcher rocket (RPG-7). Spawned and replicated like a grenade by the GrenadeDirector, but it
## flies nose first, almost straight (the definition's rocket_gravity_scale bends it down a little)
## and explodes like a frag the moment it touches anything. If it hits nothing it blows up when
## its fuse_time runs out.
##
## Sounds are AudioStreamPlayer3D children of the rocket scene, each optional:
## LaunchAudio plays where it was fired (it is top_level, so it stays there), FuseAudio is the
## whizz that flies with it. The definition's explosion_sound plays where it blows up.

## The blast goes off this far back along the flight path, so it isn't inside the wall it hit.
const BLAST_BACKOFF := 0.15
const TRAIL_SCENE: PackedScene = preload("res://scenes/effects/rocket_trail.tscn")

var exploding: bool = false
## Server: velocity before this frame's physics step (a hit has already changed it when reported).
var flight_velocity: Vector3 = Vector3.ZERO
## Server: where it hit something, once it has.
var impact_position: Vector3 = Vector3.INF


func _ready() -> void:
	# Turned by hand to face the flight path; the physics never spins it.
	lock_rotation = true
	if definition != null:
		gravity_scale = definition.rocket_gravity_scale
	face_velocity()
	var launch_audio := get_node_or_null("LaunchAudio") as Node3D
	if launch_audio != null:
		launch_audio.top_level = true
		launch_audio.global_position = global_position
	Sounds.play_child(self, &"LaunchAudio")
	start_trail()
	super._ready()


## Every peer but a headless server: the smoke trail, placed beside the rocket (in the world) so
## it can fade out after the rocket is gone.
func start_trail() -> void:
	var world := get_parent().get_parent() if get_parent() != null else null
	if not ParticleEffects.can_show() or world == null:
		return
	var trail := TRAIL_SCENE.instantiate() as RocketTrail
	trail.name = "RocketTrail_%d" % grenade_id
	world.add_child.call_deferred(trail)
	trail.ready.connect(trail.follow.bind(self), CONNECT_ONE_SHOT)


func _physics_process(delta: float) -> void:
	if multiplayer.is_server():
		face_velocity()
		flight_velocity = linear_velocity
	super._physics_process(delta)


## Points the nose (-Z) along the velocity.
func face_velocity() -> void:
	var velocity := linear_velocity
	if velocity.length_squared() < 0.01 or not velocity.is_finite():
		return
	var up := Vector3.UP if absf(velocity.normalized().dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
	global_basis = Basis.looking_at(velocity.normalized(), up)


## Server: any contact sets it off. Deferred out of the physics callback, so the blast can cast
## rays and spawn shrapnel freely.
func on_impact(_speed: float) -> void:
	if exploding or impact_position.is_finite():
		return
	impact_position = global_position
	explode.call_deferred()


## Server: blasts like a frag, a little back from the point of impact.
func explode() -> void:
	if exploding or not armed or not multiplayer.is_server():
		return
	exploding = true
	exploded = true
	var direction := flight_velocity.normalized() if flight_velocity.length_squared() > 0.01 else Vector3.ZERO
	var hit_point := impact_position if impact_position.is_finite() else global_position
	var center := hit_point - direction * BLAST_BACKOFF
	var explosion_service := get_node_or_null("/root/GameRoot/ExplosionService")
	if explosion_service != null:
		explosion_service.call("explode", center, definition, owner_peer_id, "launcher")
	queue_free()
