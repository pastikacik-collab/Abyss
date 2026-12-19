extends "res://tests/test_case.gd"


func run_tests() -> Variant:
	use_server_peer()
	var state_script: GDScript = load("res://scripts/player/player_state.gd")
	var health_script: GDScript = load("res://scripts/player/health_component.gd")

	var actor := Node3D.new()
	var state: Node = state_script.new()
	state.name = "State"
	var health: Node = health_script.new()
	health.name = "Health"
	health.maximum_health = 100.0
	health.revive_health = 35.0
	actor.add_child(state)
	actor.add_child(health)
	root.add_child(actor)

	# PlayerState active checks
	expect_eq(state.status, state_script.LifeStatus.ALIVE, "initial status should be ALIVE")
	expect(state.is_active(), "ALIVE should be active")
	state.status = state_script.LifeStatus.INCAPACITATED
	expect(not state.is_active(), "INCAPACITATED should not be active")
	state.status = state_script.LifeStatus.ELIMINATED
	expect(not state.is_active(), "ELIMINATED should not be active")
	state.status = state_script.LifeStatus.EXTRACTED
	expect(not state.is_active(), "EXTRACTED should not be active")
	state.status = state_script.LifeStatus.ALIVE

	var events: Array[String] = []
	health.health_changed.connect(func(cur: float, max_hp: float) -> void:
		events.append("changed:%.0f/%.0f" % [cur, max_hp])
	)
	health.incapacitated.connect(func() -> void: events.append("incap"))
	health.revived.connect(func() -> void: events.append("revived"))
	health.eliminated.connect(func() -> void: events.append("elim"))

	expect_near(health.current_health, 100.0, 0.001, "health initializes to maximum_health")
	expect(not health.apply_damage(0.0), "zero damage rejected")
	expect(not health.apply_damage(-10.0), "negative damage rejected")
	expect(not health.revive(), "cannot revive while ALIVE")
	expect(not health.eliminate(), "cannot eliminate() while ALIVE")

	# Non-lethal damage
	expect(health.apply_damage(40.0), "40 damage accepted")
	expect_near(health.current_health, 60.0, 0.001, "health reduced to 60")
	expect(not health.is_incapacitated, "should not be incapacitated at 60 HP")

	# The downed state is off by default: reaching 0 health eliminates at once.
	var quick_actor := Node3D.new()
	var quick_state: Node = state_script.new()
	quick_state.name = "State"
	var quick_health: Node = health_script.new()
	quick_health.name = "Health"
	quick_actor.add_child(quick_state)
	quick_actor.add_child(quick_health)
	root.add_child(quick_actor)
	expect(not quick_health.incapacitation_enabled, "players are not downed before dying")
	expect(quick_health.apply_damage(150.0), "lethal damage accepted")
	expect(not quick_health.is_incapacitated, "lethal damage does not down the player")
	expect_eq(quick_state.status, state_script.LifeStatus.ELIMINATED, "lethal damage eliminates at once")
	quick_actor.free()

	# With the downed state on: lethal damage -> INCAPACITATED
	health.incapacitation_enabled = true
	expect(health.apply_damage(90.0), "overkill damage accepted")
	expect_near(health.current_health, 0.0, 0.001, "health clamps to 0")
	expect(health.is_incapacitated, "is_incapacitated should be true")
	expect_eq(state.status, state_script.LifeStatus.INCAPACITATED, "status becomes INCAPACITATED")

	# Revive -> ALIVE
	expect(health.revive(), "revive should succeed when incapacitated")
	expect(not health.is_incapacitated, "is_incapacitated clears on revive")
	expect_near(health.current_health, 35.0, 0.001, "revive restores revive_health")
	expect_eq(state.status, state_script.LifeStatus.ALIVE, "status returns to ALIVE")

	# Damage while incapacitated -> ELIMINATED
	expect(health.apply_damage(35.0), "second lethal hit incapacitates")
	expect(health.apply_damage(5.0), "damage while incapacitated eliminates")
	expect_eq(state.status, state_script.LifeStatus.ELIMINATED, "status becomes ELIMINATED")

	# Direct eliminate() from INCAPACITATED
	var actor2 := Node3D.new()
	var state2: Node = state_script.new()
	state2.name = "State"
	var health2: Node = health_script.new()
	health2.name = "Health"
	actor2.add_child(state2)
	actor2.add_child(health2)
	root.add_child(actor2)
	health2.incapacitation_enabled = true
	expect(health2.apply_damage(100.0), "actor2 incapacitated")
	expect(health2.eliminate(), "eliminate() succeeds from INCAPACITATED")
	expect_eq(state2.status, state_script.LifeStatus.ELIMINATED, "actor2 status becomes ELIMINATED")

	# Non-server client guard
	use_client_peer()
	expect(not health2.apply_damage(10.0), "non-server cannot apply_damage")
	expect(not health2.revive(), "non-server cannot revive")
	expect(not health2.eliminate(), "non-server cannot eliminate")
	use_server_peer()

	expect(events.has("incap") and events.has("revived") and events.has("elim"), "all lifecycle signals emitted")

	actor.free()
	actor2.free()
	return true
