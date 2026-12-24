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
	health.uses_body_parts = false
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
	quick_health.uses_body_parts = false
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
	health2.uses_body_parts = false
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

	test_vital_parts()
	test_destroyed_part_spreads_damage()
	test_general_damage_and_blast()
	test_body_part_revive_and_reset()
	test_silhouette()
	return true


## 100 per part whatever the game is tuned to, so changing body part health doesn't break these tests.
func create_body() -> HealthComponent:
	var actor := Node3D.new()
	var state := PlayerState.new()
	state.name = "State"
	var health := HealthComponent.new()
	health.name = "Health"
	health.head_max_health = 100.0
	health.torso_max_health = 100.0
	health.stomach_max_health = 100.0
	health.arm_max_health = 100.0
	health.leg_max_health = 100.0
	actor.add_child(state)
	actor.add_child(health)
	root.add_child(actor)
	return health


## Every part should have `usual` health, but for the ones in `others`.
func expect_parts(health: HealthComponent, usual: float, others: Dictionary, message: String) -> void:
	var total := 0.0
	for part_name in HealthComponent.BODY_PART_NAMES:
		var expected := float(others.get(part_name, usual))
		total += expected
		expect_near(float(health.body_part_health[part_name]), expected, 0.01, "%s (%s)" % [message, part_name])
	expect_near(health.current_health, total, 0.01, "%s (total is the sum of the parts)" % message)


func test_vital_parts() -> void:
	for part_name in ["head", "torso"]:
		var health := create_body()
		expect_near(health.maximum_health, 700.0, 0.01, "maximum health is the sum of the parts")
		expect(health.apply_body_part_damage(part_name, 100.0), "%s takes damage" % part_name)
		expect(not health.is_finished(), "%s at exactly 0 is still alive" % part_name)
		expect_near(health.current_health, 600.0, 0.01, "only the hit part lost health")
		health.apply_body_part_damage(part_name, 1.0)
		expect(health.is_finished(), "a hit on the %s at 0 kills" % part_name)
		health.get_parent().free()

		var overkill := create_body()
		overkill.apply_body_part_damage(part_name, 101.0)
		expect(overkill.is_finished(), "damage taking the %s below 0 kills at once" % part_name)
		expect_near(overkill.current_health, 600.0, 0.01, "the other parts keep their health")
		overkill.get_parent().free()


func test_destroyed_part_spreads_damage() -> void:
	for part_name in ["stomach", "left_arm", "right_arm", "left_leg", "right_leg"]:
		var body := create_body()
		body.apply_body_part_damage(part_name, 1000.0)
		expect(not body.is_finished(), "destroying the %s does not kill" % part_name)
		expect_parts(body, 100.0, {part_name: 0.0}, "the destroying hit does not spill over")
		body.get_parent().free()

	var health := create_body()
	health.apply_body_part_damage("stomach", 100.0)
	health.apply_body_part_damage("stomach", 30.0)
	expect_parts(health, 95.0, {"stomach": 0.0}, "a hit on the destroyed stomach is split over the other six")
	health.apply_body_part_damage("left_leg", 92.0)
	health.apply_body_part_damage("stomach", 48.0)
	# 8 each, but the leg only had 3: its missing 5 goes to the other five.
	expect_parts(health, 86.0, {"stomach": 0.0, "left_leg": 0.0}, "what a nearly empty part cannot absorb goes to the rest")
	for part_name in ["head", "left_arm", "right_arm", "right_leg"]:
		health.apply_body_part_damage(part_name, 86.0)
	health.apply_body_part_damage("left_leg", 20.0)
	expect_parts(health, 0.0, {"torso": 66.0}, "a head at 0 gets no share of spread damage")
	expect(not health.is_finished(), "spread damage skipping the empty head does not kill")
	health.apply_body_part_damage("left_leg", 66.0)
	expect(not health.is_finished(), "the thorax at exactly 0 is still alive")
	health.apply_body_part_damage("left_leg", 1.0)
	expect(health.is_finished(), "any damage kills once no part has health")
	health.get_parent().free()

	var spread_kill := create_body()
	spread_kill.apply_body_part_damage("head", 95.0)
	spread_kill.apply_body_part_damage("left_leg", 100.0)
	spread_kill.apply_body_part_damage("left_leg", 42.0)
	expect(spread_kill.is_finished(), "a spread share taking the head below 0 kills")
	spread_kill.get_parent().free()


func test_general_damage_and_blast() -> void:
	var health := create_body()
	health.apply_damage(70.0)
	expect_parts(health, 90.0, {}, "damage without a hit part is split over all parts")
	expect(health.destroy_body_part("left_leg"), "a blast destroys a leg")
	expect(not health.destroy_body_part("left_leg"), "a destroyed part cannot be destroyed again")
	expect(not health.is_finished(), "losing a leg does not kill")
	expect(health.destroy_body_part("torso"), "a blast destroys the torso")
	expect(health.is_finished(), "a blast destroying the torso kills")
	health.get_parent().free()

	var killed := create_body()
	expect(killed.kill(), "kill() eliminates at full health")
	expect(killed.is_finished() and not killed.kill(), "a dead body cannot be killed again")
	killed.get_parent().free()


func test_body_part_revive_and_reset() -> void:
	var health := create_body()
	health.incapacitation_enabled = true
	health.apply_body_part_damage("head", 150.0)
	expect(health.is_incapacitated, "with the downed state on a lethal hit downs the player")
	expect(health.revive(), "a downed player can be revived")
	expect_parts(health, 100.0, {"head": 35.0}, "revive restores only the vital part that was too low")
	health.reset_health()
	expect_parts(health, 100.0, {}, "reset refills every part")
	health.get_parent().free()


func test_silhouette() -> void:
	var script: GDScript = load("res://scripts/ui/body_health_silhouette.gd")
	expect_eq(script.get_part_color(100.0, 100.0), script.COLOR_FULL, "a full part is green")
	expect_eq(script.get_part_color(50.0, 100.0), script.COLOR_HALF, "a half-empty part is yellow")
	expect(script.get_part_color(1.0, 100.0).is_equal_approx(script.COLOR_LOW.lerp(script.COLOR_HALF, 0.02)), "a nearly empty part is red")
	expect_eq(script.get_part_color(0.0, 100.0), script.COLOR_DESTROYED, "a part at 0 is black")
	for part_name in HealthComponent.BODY_PART_NAMES:
		expect(not Geometry2D.triangulate_polygon(script.get_part_outline(part_name)).is_empty(), "the %s outline can be filled" % part_name)
		var area := Rect2(Vector2(-script.DESIGN_SIZE.x * 0.5, 0.0), script.DESIGN_SIZE)
		for point: Vector2 in script.get_part_outline(part_name):
			expect(area.has_point(point), "the %s outline stays inside the figure" % part_name)

	expect(script.get_meter_fill(0.0).is_empty(), "no blood, an empty drop")
	for fraction: float in [0.01, 0.5, 1.0]:
		var fill: Array[PackedVector2Array] = script.get_meter_fill(fraction)
		expect(fill.size() == 1 and not Geometry2D.triangulate_polygon(fill[0]).is_empty(), "the drop can be drawn at %.2f" % fraction)

	var figure: Control = script.new()
	root.add_child(figure)
	expect(not figure.visible, "no figure without a player")
	var health := create_body()
	figure.track(health)
	expect(figure.visible, "the figure shows for a player")
	health.get_parent().free()
	figure.track(null)
	expect(not figure.visible, "the figure hides once the player is gone")
	figure.free()
