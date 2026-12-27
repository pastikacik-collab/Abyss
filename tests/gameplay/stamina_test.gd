extends "res://tests/test_case.gd"
## Stamina: sprinting drains it (4 s) and runs it dry, then the player is out of breath and walks
## until it is full again (4 s); used only partly it can sprint again at once; it fills only after a
## short rest, a respawn fills it, and the HUD bar shows it.

const STEP := 1.0 / 60.0


func run_tests() -> Variant:
	test_component()
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	await physics_frame
	await test_sprinting(fixture)
	test_bar()
	fixture.dispose()
	return true


func test_component() -> void:
	var stamina := StaminaComponent.new()
	root.add_child(stamina)
	expect(stamina.can_sprint(), "a full bar can sprint")
	stamina.tick(1.0, true)
	expect_near(stamina.current_stamina, stamina.maximum_stamina - stamina.sprint_drain_per_second, 0.01, "sprinting drains it")
	stamina.tick(stamina.regen_delay * 0.5, false)
	expect_near(stamina.current_stamina, stamina.maximum_stamina - stamina.sprint_drain_per_second, 0.01, "it doesn't fill right after a sprint")
	stamina.tick(stamina.regen_delay * 0.5, false)
	stamina.tick(0.5, false)
	expect(stamina.current_stamina > stamina.maximum_stamina - stamina.sprint_drain_per_second, "after a short rest it fills")
	expect(stamina.can_sprint(), "used only partly, sprinting goes on at once")
	var seconds := 0.0
	while stamina.can_sprint() and seconds < 30.0:
		stamina.tick(STEP, true)
		seconds += STEP
	expect_near(seconds, stamina.maximum_stamina / stamina.sprint_drain_per_second, 0.6, "a full bar lasts %d s of sprinting" % roundi(stamina.maximum_stamina / stamina.sprint_drain_per_second))
	expect(stamina.is_exhausted, "run dry, the player is out of breath")
	for step in range(roundi((stamina.regen_delay + 0.5) / STEP)):
		stamina.tick(STEP, false)
		seconds += STEP
	expect(stamina.current_stamina > 0.0 and not stamina.can_sprint(), "a little breath back is not enough to sprint")
	while not stamina.can_sprint() and seconds < 60.0:
		stamina.tick(STEP, false)
		seconds += STEP
	expect(stamina.current_stamina >= stamina.maximum_stamina * stamina.recover_fraction - 0.5, "sprinting comes back at %d%%" % roundi(stamina.recover_fraction * 100.0))
	for step in range(600):
		stamina.tick(STEP, false)
	expect_near(stamina.current_stamina, stamina.maximum_stamina, 0.01, "and the bar fills up all the way")
	stamina.current_stamina = 10.0
	stamina.is_exhausted = true
	stamina.reset()
	expect(stamina.can_sprint() and is_equal_approx(stamina.current_stamina, stamina.maximum_stamina), "a reset fills it")
	stamina.queue_free()


func test_sprinting(fixture: RefCounted) -> void:
	fixture.players.spawn_player(0)
	var player: CharacterBody3D = fixture.players.get_player(0)
	player.position = Vector3(0.0, 0.05, 0.0)
	await physics_frame
	for step in range(4):
		player.simulate_server_movement(STEP)
	var stamina := player.get_node("Stamina") as StaminaComponent
	expect(stamina != null, "a player has stamina")
	player.rotation.y = 0.0
	player.move_input = Vector2(0.0, -1.0)
	player.sprint_input = true
	for step in range(60):
		player.simulate_server_movement(STEP)
	var horizontal := Vector2(player.velocity.x, player.velocity.z).length()
	expect_near(horizontal, player.SPRINT_SPEED, 0.05, "with stamina the player sprints")
	expect(stamina.current_stamina < stamina.maximum_stamina, "and it costs stamina")
	var seconds := 1.0
	while stamina.can_sprint() and seconds < 30.0:
		player.simulate_server_movement(STEP)
		seconds += STEP
	expect(seconds < 30.0, "nobody sprints non-stop: stamina runs out")
	for step in range(30):
		player.simulate_server_movement(STEP)
	horizontal = Vector2(player.velocity.x, player.velocity.z).length()
	expect_near(horizontal, player.MOVE_SPEED, 0.05, "out of breath, holding shift only walks")
	player.sprint_input = false
	player.move_input = Vector2.ZERO
	for step in range(120):
		player.simulate_server_movement(STEP)
	expect(stamina.current_stamina > 0.0, "standing, it fills again")
	stamina.current_stamina = 50.0
	player.move_input = Vector2(1.0, 0.0)
	player.sprint_input = true
	player.simulate_server_movement(STEP)
	expect(stamina.current_stamina >= 50.0, "a sideways run isn't a sprint and costs nothing")
	player.move_input = Vector2.ZERO
	player.sprint_input = false
	player.call("reset_for_playtest", Vector3(0.0, 0.05, 0.0))
	expect_near(stamina.current_stamina, stamina.maximum_stamina, 0.01, "a respawn fills it")
	fixture.players.call("remove_player", 0)
	await physics_frame


func test_bar() -> void:
	var stamina := StaminaComponent.new()
	root.add_child(stamina)
	var bar := StaminaBar.new()
	root.add_child(bar)
	bar.track(stamina)
	bar.full_time = StaminaBar.FULL_LINGER
	bar.refresh()
	expect(not bar.visible, "a full bar is hidden")
	stamina.current_stamina = stamina.maximum_stamina * 0.4
	bar.refresh()
	expect(bar.visible and is_equal_approx(bar.modulate.a, 1.0), "it shows once used")
	expect_near(bar.shown_fraction, 0.4, 0.001, "how much is left")
	expect_eq(bar.figure.text, "40%", "also as a figure")
	expect_eq(bar.title.text, StaminaBar.TEXT_STAMINA, "under its name")
	expect_eq(bar.get_fill_color(), StaminaBar.COLOR_FILL, "in light ink")
	stamina.current_stamina = stamina.maximum_stamina * 0.2
	bar.refresh()
	expect_eq(bar.get_fill_color(), StaminaBar.COLOR_LOW, "amber when low")
	stamina.is_exhausted = true
	bar.refresh()
	expect_eq(bar.title.text, StaminaBar.TEXT_EXHAUSTED, "out of breath it says so")
	expect(bar.get_fill_color().r > bar.get_fill_color().g * 2.0, "in red")
	stamina.is_exhausted = false
	stamina.current_stamina = stamina.maximum_stamina
	bar.refresh(0.1)
	expect(bar.is_showing(), "back to full it stays a moment")
	for step in range(60):
		bar.refresh(STEP)
	expect(not bar.visible, "then fades away")
	bar.track(null)
	bar.refresh()
	expect(not bar.visible, "nothing with no player")
	bar.queue_free()
	stamina.queue_free()
