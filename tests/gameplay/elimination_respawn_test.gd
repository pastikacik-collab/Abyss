extends "res://tests/test_case.gd"
## Regression tests: one kill per death, no reuse of a dying body, no phantom server body.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
var eliminations: Array = []
var notified: Array = []
func record_player_elimination(killer_peer_id: int, eliminated_peer_id: int) -> void:
	eliminations.append([killer_peer_id, eliminated_peer_id])
func notify_player_eliminated(peer_id: int) -> void:
	notified.append(peer_id)
func get_player_name(_peer_id: int) -> String:
	return "Tester"
"""


func run_tests() -> Variant:
	test_respawnable_peer_selection()
	await test_single_elimination_and_respawn()
	return true


func test_respawnable_peer_selection() -> void:
	var game_root_script: GDScript = load("res://scripts/game/game_root.gd")
	var connected := PackedInt32Array([200, 300])
	var dedicated: Array[int] = game_root_script.select_respawnable_peer_ids([200, 300], 1, connected)
	expect_eq(dedicated, [200, 300] as Array[int], "dedicated server should not respawn its own peer id")
	var listen: Array[int] = game_root_script.select_respawnable_peer_ids([1, 200], 1, connected)
	expect_eq(listen, [1, 200] as Array[int], "listen-server host with a player should be respawned")
	var stale: Array[int] = game_root_script.select_respawnable_peer_ids([200, 999], 1, connected)
	expect_eq(stale, [200] as Array[int], "disconnected peers should not be respawned")


func test_single_elimination_and_respawn() -> void:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, true)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	var game_root: Node = fixture.game_root
	var registry: Node3D = fixture.players
	await physics_frame

	registry.spawn_player(0)
	var victim: CharacterBody3D = registry.get_player(0)
	var health: Node = victim.get_node("Health")
	var state: Node = victim.get_node("State")

	# Kill the player through normal damage.
	health.call("apply_damage", 1000.0)
	health.call("apply_damage", 1.0)
	expect_eq(int(state.get("status")), 2, "second hit on an incapacitated player should eliminate them")
	expect(registry.eliminate_player(0, 7), "first elimination should be handled")

	# Further bullets and elimination calls must not count again.
	expect(not health.call("apply_damage", 50.0), "an eliminated player should take no more damage")
	expect(not health.call("apply_body_part_damage", "head", 50.0), "an eliminated player should take no body-part damage")
	expect(not registry.eliminate_player(0, 7), "a second elimination of the same body should be ignored")
	expect(not registry.eliminate_player(0, 8), "another killer should not get credit for the same death")
	expect_eq(game_root.get("eliminations").size(), 1, "exactly one kill/death should be recorded")
	expect_eq(game_root.get("notified").size(), 1, "the elimination screen should be shown once")
	expect(registry.get_player(0) == null, "a dying body should not be returned by get_player")
	var hitboxes_off := true
	for hitbox in victim.find_children("*", "Area3D", true, false):
		if (hitbox as Area3D).collision_layer != 0:
			hitboxes_off = false
	expect(hitboxes_off, "a dying body's hitboxes should stop catching bullets")

	# Respawn while the dying body still exists: a fresh body, never the dying one.
	registry.respawn_peers([0] as Array[int])
	var respawned: CharacterBody3D = registry.get_player(0)
	expect(respawned != null, "respawn should create a body")
	expect(respawned != victim, "respawn should not reuse the dying body")
	expect(victim.get_parent() == null, "the dying body should be removed before the new one spawns")
	expect_eq(count_bodies_for_peer(registry, 0), 1, "only one body should exist for the peer")

	# Outlive the old body's free timer: the respawned player must survive it.
	await create_timer(0.4).timeout
	expect(is_instance_valid(respawned) and respawned.is_inside_tree(), "the respawned body should survive the old free timer")
	expect_eq(count_bodies_for_peer(registry, 0), 1, "still exactly one body after the timer")
	expect(registry.get_player(0) == respawned, "lookup should return the respawned body")


func count_bodies_for_peer(registry: Node3D, peer_id: int) -> int:
	var count := 0
	for child in registry.get_children():
		if child is CharacterBody3D and int(child.get("peer_id")) == peer_id:
			count += 1
	return count
