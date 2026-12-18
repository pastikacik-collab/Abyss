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

	# Each effect is an editable scene: a OneShotEffect root with one-shot particle systems.
	var scenes := {
		"explosion": effects.EXPLOSION_SCENE,
		"surface impact": effects.SURFACE_IMPACT_SCENE,
		"flesh impact": effects.FLESH_IMPACT_SCENE,
	}
	for label in scenes:
		var effect: Node3D = (scenes[label] as PackedScene).instantiate()
		expect(effect.has_method("play") and effect.has_method("get_duration"), "%s root plays itself" % label)
		var systems: Array = effect.call("get_particle_systems")
		expect(systems.size() >= 2, "%s has its particle layers" % label)
		var all_one_shot := true
		for particles in systems:
			if not (particles as GPUParticles3D).one_shot:
				all_one_shot = false
		expect(all_one_shot, "%s particles fire once" % label)
		expect(float(effect.call("get_duration")) > 0.2, "%s knows how long it lasts" % label)
		effect.free()
	var explosion: Node3D = effects.EXPLOSION_SCENE.instantiate()
	expect(explosion.get("flash_light") is Light3D, "the explosion flashes a light")
	expect(float(explosion.call("get_duration")) >= 3.0, "the explosion lasts as long as its smoke")
	explosion.free()
	expect(effects.get_impact_scene(flesh) == effects.FLESH_IMPACT_SCENE, "flesh hits use the blood scene")
	expect(effects.get_impact_scene(surface) == effects.SURFACE_IMPACT_SCENE, "surface hits use the sparks scene")

	# Spawning places the scene at the hit, facing out of the surface, and it frees itself.
	var spawned: Node3D = effects.spawn_scene(effects.SURFACE_IMPACT_SCENE, root, Vector3(1.0, 2.0, 3.0), Vector3.RIGHT)
	expect(spawned != null and spawned.is_inside_tree(), "spawn_scene adds the effect to the tree")
	expect(spawned.global_position.is_equal_approx(Vector3(1.0, 2.0, 3.0)), "the effect sits at the hit point")
	expect(spawned.global_basis.y.is_equal_approx(Vector3.RIGHT), "the effect faces out of the surface")
	await create_timer(float(spawned.call("get_duration")) + 0.2).timeout
	expect(not is_instance_valid(spawned), "the effect frees itself when finished")

	# Impact effects face out of the surface that was hit.
	for normal in [Vector3.UP, Vector3.FORWARD, Vector3(1.0, 1.0, 0.0).normalized(), Vector3.DOWN]:
		var basis: Basis = effects.basis_with_up(normal)
		expect(basis.y.is_equal_approx(normal), "effect +Y follows the hit normal %s" % normal)
		expect_near(absf(basis.determinant()), 1.0, 0.001, "effect basis stays orthonormal for %s" % normal)
	expect(effects.basis_with_up(Vector3.ZERO).y.is_equal_approx(Vector3.UP), "a missing normal points up")

	# The smoke cloud keeps pouring for its duration, then stops, fades and frees itself.
	var cloud: Node3D = load("res://scenes/effects/smoke_cloud.tscn").instantiate()
	cloud.set("duration", 0.2)
	root.add_child(cloud)
	var cloud_layers: Array = cloud.call("get_particle_systems")
	expect(cloud_layers.size() >= 1 and (cloud_layers[0] as GPUParticles3D).emitting, "smoke pours out once placed")
	expect(not (cloud_layers[0] as GPUParticles3D).one_shot, "smoke keeps emitting, not one burst")
	await create_timer(0.35).timeout
	expect(bool(cloud.get("stopped")), "smoke stops pouring after its duration")
	expect(not (cloud_layers[0] as GPUParticles3D).emitting, "the emitters are off once stopped")
	cloud.queue_free()
	expect(effects.spawn_smoke(load("res://scenes/effects/smoke_cloud.tscn"), root, Vector3.ZERO, 5.0) == null,
		"no smoke particles on a headless server")

	# A headless dedicated server never builds particles.
	expect(effects.spawn_explosion(root, Vector3.ZERO, 1.0) == null, "no explosion particles on a headless server")
	expect(effects.spawn_impact(root, Vector3.ZERO, Vector3.UP, flesh) == null, "no impact particles on a headless server")
	return true
