extends SceneTree
## Base SceneTree harness for deterministic headless unit and integration tests.

var assertions := 0
var failures := 0


func _initialize() -> void:
	await process_frame
	var completed: Variant = await run_tests()
	if completed != true:
		failures += 1
		printerr("FAIL: run_tests() did not complete cleanly (runtime error or missing return true).")
	finish()


func run_tests() -> Variant:
	return true


func ensure_multiplayer() -> MultiplayerAPI:
	var api := get_multiplayer()
	if api == null:
		api = MultiplayerAPI.create_default_interface()
		set_multiplayer(api)
	return api


func use_server_peer() -> void:
	ensure_multiplayer().multiplayer_peer = OfflineMultiplayerPeer.new()


func use_client_peer() -> void:
	var client_peer := ENetMultiplayerPeer.new()
	client_peer.create_client("127.0.0.1", 2456)
	ensure_multiplayer().multiplayer_peer = client_peer


func expect(condition: bool, message: String) -> void:
	assertions += 1
	if not condition:
		failures += 1
		printerr("FAIL: %s" % message)


func expect_eq(actual: Variant, expected: Variant, message: String) -> void:
	assertions += 1
	if actual != expected:
		failures += 1
		printerr("FAIL: %s (expected %s, got %s)" % [message, str(expected), str(actual)])


func expect_near(actual: float, expected: float, tolerance: float, message: String) -> void:
	assertions += 1
	if absf(actual - expected) > tolerance:
		failures += 1
		printerr("FAIL: %s (expected %.4f +/- %.4f, got %.4f)" % [message, expected, tolerance, actual])


func expect_vec3_near(actual: Vector3, expected: Vector3, tolerance: float, message: String) -> void:
	assertions += 1
	if actual.distance_to(expected) > tolerance:
		failures += 1
		printerr("FAIL: %s (expected %s, got %s)" % [message, str(expected), str(actual)])


func finish() -> void:
	if failures > 0:
		printerr("%s FAILED (%d/%d assertions failed)." % [get_script().resource_path, failures, assertions])
		quit(1)
		return
	print("%s passed (%d assertions)." % [get_script().resource_path, assertions])
	quit(0)
