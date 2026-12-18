class_name Grenade
extends RigidBody3D
## A thrown grenade. The server simulates its physics and fuse; clients follow replicated state.

const STATE_SEND_INTERVAL := 1.0 / 20.0
const CLIENT_FOLLOW_SPEED := 18.0

var grenade_id: int = 0
var owner_peer_id: int = 0
var fuse_remaining: float = 3.5
var definition: GrenadeDefinition
var exploded: bool = false
var state_timer: float = 0.0
var target_position: Vector3 = Vector3.ZERO
var target_rotation: Quaternion = Quaternion.IDENTITY


func _ready() -> void:
	add_to_group("grenades")
	target_position = global_position
	target_rotation = quaternion
	if not multiplayer.is_server():
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true


func _physics_process(delta: float) -> void:
	if multiplayer.is_server():
		fuse_remaining -= delta
		if fuse_remaining <= 0.0:
			explode()
			return
		state_timer += delta
		if state_timer >= STATE_SEND_INTERVAL:
			state_timer = 0.0
			sync_state.rpc(global_position, quaternion)
	else:
		var weight := minf(delta * CLIENT_FOLLOW_SPEED, 1.0)
		global_position = global_position.lerp(target_position, weight)
		quaternion = quaternion.slerp(target_rotation, weight)


## Server: blows up once, then the spawner removes this grenade on every peer.
func explode() -> void:
	if exploded or not multiplayer.is_server():
		return
	exploded = true
	var explosion_service := get_node_or_null("/root/GameRoot/ExplosionService")
	if explosion_service != null:
		explosion_service.call("explode", global_position, definition, owner_peer_id)
	queue_free()


@rpc("authority", "call_remote", "unreliable_ordered")
func sync_state(server_position: Vector3, server_rotation: Quaternion) -> void:
	target_position = server_position
	target_rotation = server_rotation
