extends RigidBody3D
## Small weapon-owned casing effect that plays a single impact when it lands.

const MAX_LIFETIME := 8.0

@onready var impact_audio: AudioStreamPlayer3D = $ImpactAudio

var has_impacted := false


func _ready() -> void:
	contact_monitor = true
	max_contacts_reported = 1
	collision_mask = 0xFFFFFFFF
	body_entered.connect(_on_body_entered)
	get_tree().create_timer(MAX_LIFETIME).timeout.connect(queue_free)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not has_impacted and state.get_contact_count() > 0:
		call_deferred("_on_body_entered", state.get_contact_collider_object(0))


func _on_body_entered(_body: Node) -> void:
	if has_impacted:
		return
	has_impacted = true
	#freeze = true
	if impact_audio.stream == null:
		queue_free()
		return
	impact_audio.volume_db = 4.0
	impact_audio.finished.connect(queue_free, CONNECT_ONE_SHOT)
	impact_audio.play()
