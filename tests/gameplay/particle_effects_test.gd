extends "res://tests/test_case.gd"
## Particle effects: impact classification, burst setup, orientation, and server safety.


func run_tests() -> Variant:
	var effects: GDScript = load("res://scripts/effects/particle_effects.gd")
	var projectiles: GDScript = load("res://scripts/weapons/projectile_service.gd")
	var surface: int = effects.ImpactKind.SURFACE
	var flesh: int = effects.ImpactKind.FLESH

	# What a bullet hit decides the effect.
	var wall := StaticBody3D.new()
	var body_part := Area3D.new()
	body_part.add_to_group("player_hitboxes")
	var bot := CharacterBody3D.new()
	bot.add_to_group("bots")
	expect_eq(projectiles.get_impact_kind(wall), surface, "walls and floors throw sparks and dust")
	expect_eq(projectiles.get_impact_kind(body_part), flesh, "player hitboxes bleed")
	expect_eq(projectiles.get_impact_kind(bot), flesh, "bots bleed")
	expect_eq(projectiles.get_impact_kind(null), surface, "unknown colliders fall back to surface")
	wall.free()
	body_part.free()
	bot.free()

	# A burst is a one-shot, explosive GPU particle system with its look set up.
	var burst: GPUParticles3D = effects.create_burst({
		"amount": 12, "lifetime": 0.5, "velocity": Vector2(2.0, 4.0), "spread": 30.0,
		"quad": 0.1, "colors": effects.fade(Color.RED, 1.0), "unshaded": true
	})
	expect_eq(burst.amount, 12, "burst uses the requested particle count")
	expect(burst.one_shot and burst.emitting, "burst fires once, immediately")
	expect_near(burst.explosiveness, 1.0, 0.001, "burst emits everything at once by default")
	var process: ParticleProcessMaterial = burst.process_material
	expect_near(process.initial_velocity_min, 2.0, 0.001, "minimum speed set")
	expect_near(process.initial_velocity_max, 4.0, 0.001, "maximum speed set")
	expect(process.color_ramp != null and process.scale_curve != null, "colour and size change over the particle's life")
	var colors: Array[Color] = effects.fade(Color.RED, 1.0)
	expect_near(colors[colors.size() - 1].a, 0.0, 0.001, "particles fade out completely")
	var quad: QuadMesh = burst.draw_pass_1
	expect(quad != null and quad.material != null, "particles draw as textured quads")
	burst.free()

	# Impact effects face out of the surface that was hit.
	for normal in [Vector3.UP, Vector3.FORWARD, Vector3(1.0, 1.0, 0.0).normalized(), Vector3.DOWN]:
		var basis: Basis = effects.basis_with_up(normal)
		expect(basis.y.is_equal_approx(normal), "effect +Y follows the hit normal %s" % normal)
		expect_near(absf(basis.determinant()), 1.0, 0.001, "effect basis stays orthonormal for %s" % normal)
	expect(effects.basis_with_up(Vector3.ZERO).y.is_equal_approx(Vector3.UP), "a missing normal points up")

	# A headless dedicated server never builds particles.
	expect(effects.spawn_explosion(root, Vector3.ZERO, 1.0) == null, "no explosion particles on a headless server")
	expect(effects.spawn_impact(root, Vector3.ZERO, Vector3.UP, flesh) == null, "no impact particles on a headless server")
	return true
