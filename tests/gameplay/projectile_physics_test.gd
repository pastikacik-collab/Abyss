extends SceneTree

const PROJECTILE_SERVICE_SCRIPT := preload("res://scripts/weapons/projectile_service.gd")


func _initialize() -> void:
	var falling_velocity: Vector3 = PROJECTILE_SERVICE_SCRIPT.apply_gravity(Vector3.ZERO, 1.0, 1.0)
	assert(falling_velocity.distance_to(Vector3(0.0, -9.81, 0.0)) < 0.001)
	var incoming_velocity := Vector3(1.0, -2.0, 0.0)
	var reflected_velocity: Vector3 = PROJECTILE_SERVICE_SCRIPT.calculate_ricochet_velocity(
		incoming_velocity,
		Vector3.UP,
		0.5
	)
	assert(reflected_velocity.distance_to(Vector3(0.5, 1.0, 0.0)) < 0.001)
	print("Projectile physics rules passed.")
	quit()
