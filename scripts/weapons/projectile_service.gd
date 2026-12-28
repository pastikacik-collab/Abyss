class_name ProjectileService
extends Node3D
## Server simulates projectile motion and collision; peers render replicated flight events.

signal bullet_whizzed(projectile_id: int, pass_position: Vector3, speed: float)
signal projectile_impact(projectile_id: int, impact_position: Vector3)
## The server says a bullet of the local player hurt somebody.
signal hit_confirmed(is_kill: bool)

const STANDARD_GRAVITY := 9.81
const MAX_ACTIVE_PROJECTILES := 512
const WHIZZ_DISTANCE := 2.0
const MIN_RICOCHET_INCIDENCE := 0.9
const SURFACE_OFFSET := 0.015
## A projectile this close to its maximum range counts as spent. Without it, clamping the last
## steps to the remaining range shrinks them below float precision and the projectile hangs there.
const RANGE_EPSILON := 0.001
## Most projectiles one shot can fire (buckshot); predicted tracers are keyed per pellet.
const MAX_PELLETS_PER_SHOT := 32
const BULLET_WHIZZ_STREAMS: Array[AudioStream] = [
	preload("res://audio/effects/whizz1.mp3"),
	preload("res://audio/effects/whizz2.mp3")
]
const WHIZZ_MIN_PITCH_SCALE := 0.85
const WHIZZ_MAX_PITCH_SCALE := 1.2
const WHIZZ_MIN_VOLUME_DB := -8.0
const WHIZZ_MAX_VOLUME_DB := -2.0
const PROJECTILE_VISUAL_SCENE: PackedScene = preload("res://scenes/weapons/projectile_visual.tscn")
## Debug bullet trails (a match setting the admin can turn on).
const DEBUG_COLOR := Color(1.0, 0.1, 0.1, 1.0)
const DEBUG_LIFETIME := 8.0
const DEBUG_SPHERE_RADIUS := 0.05

@onready var combat_service: CombatService = get_node("/root/GameRoot/CombatService")
@onready var players: PlayerRegistry = get_node("/root/GameRoot/World/Players")

var active_projectiles: Dictionary[int, Dictionary] = {}
var projectile_visuals: Dictionary[int, Dictionary] = {}
## Prediction key (shot id and pellet, see get_prediction_key) -> predicted visual id.
var predicted_visuals_by_shot: Dictionary[int, int] = {}
var next_projectile_id := 1
var next_predicted_visual_id := -1
var random := RandomNumberGenerator.new()
## Server: where everyone has been, for checking shots against what the shooter saw.
var history := HitboxHistory.new()
var shot_log := ShotLog.new()


func _ready() -> void:
	random.randomize()
	multiplayer.peer_disconnected.connect(shot_log.forget_peer)


func _physics_process(delta: float) -> void:
	update_projectile_visuals(delta)
	if multiplayer.is_server():
		history.record(Engine.get_physics_frames(), get_actors())
		simulate_projectiles(delta)


## Everybody a bullet can hurt: living players and bots.
func get_actors() -> Array[CharacterBody3D]:
	var actors := players.get_players()
	for node in get_tree().get_nodes_in_group("bots"):
		if node is CharacterBody3D and not node.is_queued_for_deletion():
			actors.append(node as CharacterBody3D)
	return actors


## Client: the server tick the local player sees whoever they aim at as of (HitboxHistory).
func get_view_tick(shooter: Node3D, origin: Vector3, direction: Vector3) -> float:
	var others := get_actors()
	others.erase(shooter)
	return HitboxHistory.get_view_tick(others, origin, direction)


## Server: whether a wall is between two points.
func is_blocked_by_world(from: Vector3, to: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 0xFFFFFFFF & ~GroundLoot.COLLISION_LAYER
	query.exclude = history.get_rids()
	return not get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func can_spawn_projectile() -> bool:
	return multiplayer.is_server() and active_projectiles.size() < MAX_ACTIVE_PROJECTILES


## Server: one bullet. source is what fired it (see CombatService.LAST_HIT_META). rewind_ticks is how
## far in the past its shooter saw everybody (see HitboxHistory.get_rewind).
func spawn_projectile(
	owner_peer_id: int,
	bullet: BulletInstance,
	origin: Vector3,
	direction: Vector3,
	excluded_rids: Array[RID],
	client_shot_id: int = 0,
	pellet_index: int = 0,
	source: String = "",
	rewind_ticks: float = 0.0
) -> int:
	if not can_spawn_projectile() or bullet == null or bullet.definition == null:
		return -1
	if not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.0001:
		return -1
	var projectile_id := next_projectile_id
	next_projectile_id += 1
	var initial_velocity := direction.normalized() * bullet.definition.muzzle_velocity
	active_projectiles[projectile_id] = {
		"owner_peer_id": owner_peer_id,
		"source": source,
		"bullet": bullet,
		"position": origin,
		"velocity": initial_velocity,
		"gravity_scale": bullet.definition.gravity_scale,
		"maximum_range": bullet.definition.maximum_range,
		"distance_travelled": 0.0,
		"ricochets": 0,
		"damage_scale": 1.0,
		"penetration": bullet.definition.penetration,
		"excluded_rids": excluded_rids.duplicate(),
		"rewind_ticks": rewind_ticks
	}
	projectile_fired.rpc(
		projectile_id,
		owner_peer_id,
		origin,
		initial_velocity,
		bullet.definition.gravity_scale,
		bullet.definition.maximum_range,
		client_shot_id,
		pellet_index
	)
	if DisplayServer.get_name() != "headless":
		create_projectile_visual(
			projectile_id,
			owner_peer_id,
			origin,
			initial_velocity,
			bullet.definition.gravity_scale,
			bullet.definition.maximum_range,
			client_shot_id
		)
	return projectile_id


## Server: launches a burst of fragments from one point. Clients get a single RPC and rebuild
## the same directions from the seed. Returns the projectile ids created.
func spawn_fragment_burst(
	owner_peer_id: int,
	bullet_definition: BulletDefinition,
	origin: Vector3,
	count: int,
	burst_seed: int,
	source: String = ""
) -> Array[int]:
	var ids: Array[int] = []
	if not multiplayer.is_server() or bullet_definition == null or count <= 0 or not origin.is_finite():
		return ids
	var spawn_count := mini(count, MAX_ACTIVE_PROJECTILES - active_projectiles.size())
	if spawn_count <= 0:
		return ids
	var bullet := BulletInstance.new(bullet_definition, 0)
	var directions := generate_fragment_directions(burst_seed, spawn_count)
	var first_id := next_projectile_id
	var no_exclusions: Array[RID] = []
	for direction in directions:
		var projectile_id := next_projectile_id
		next_projectile_id += 1
		active_projectiles[projectile_id] = {
			"owner_peer_id": owner_peer_id,
			"source": source,
			"bullet": bullet,
			"position": origin,
			"velocity": direction * bullet_definition.muzzle_velocity,
			"gravity_scale": bullet_definition.gravity_scale,
			"maximum_range": bullet_definition.maximum_range,
			"distance_travelled": 0.0,
			"ricochets": 0,
			"damage_scale": 1.0,
			"penetration": bullet_definition.penetration,
			"excluded_rids": no_exclusions.duplicate()
		}
		ids.append(projectile_id)
	fragment_burst_fired.rpc(
		first_id,
		spawn_count,
		owner_peer_id,
		origin,
		burst_seed,
		bullet_definition.muzzle_velocity,
		bullet_definition.gravity_scale,
		bullet_definition.maximum_range
	)
	if DisplayServer.get_name() != "headless":
		create_fragment_burst_visuals(
			first_id, spawn_count, owner_peer_id, origin, burst_seed,
			bullet_definition.muzzle_velocity, bullet_definition.gravity_scale, bullet_definition.maximum_range
		)
	return ids


## Same seed and count always give the same directions, on every peer. Fragments fly out in all
## directions but mostly level or upward, so few are wasted straight into the ground.
static func generate_fragment_directions(burst_seed: int, count: int) -> Array[Vector3]:
	var rng := RandomNumberGenerator.new()
	rng.seed = burst_seed
	var directions: Array[Vector3] = []
	for _index in range(count):
		var y := rng.randf_range(-0.15, 1.0)
		var angle := rng.randf_range(0.0, TAU)
		var ring := sqrt(maxf(1.0 - y * y, 0.0))
		directions.append(Vector3(cos(angle) * ring, y, sin(angle) * ring).normalized())
	return directions


func create_fragment_burst_visuals(
	first_id: int,
	count: int,
	owner_peer_id: int,
	origin: Vector3,
	burst_seed: int,
	speed: float,
	gravity_scale: float,
	maximum_range: float
) -> void:
	var directions := generate_fragment_directions(burst_seed, count)
	for index in range(directions.size()):
		create_projectile_visual(
			first_id + index, owner_peer_id, origin, directions[index] * speed, gravity_scale, maximum_range
		)


@rpc("authority", "call_remote", "reliable")
func fragment_burst_fired(
	first_id: int,
	count: int,
	owner_peer_id: int,
	origin: Vector3,
	burst_seed: int,
	speed: float,
	gravity_scale: float,
	maximum_range: float
) -> void:
	if multiplayer.is_server() or count <= 0 or count > MAX_ACTIVE_PROJECTILES:
		return
	create_fragment_burst_visuals(
		first_id, count, owner_peer_id, origin, burst_seed, speed, gravity_scale, maximum_range
	)


## What a projectile meets on one step: walls as they are now, players and bots as its shooter saw
## them.
func find_projectile_hit(projectile: Dictionary, from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collide_with_areas = true
	# Bullets fly through ground loot.
	query.collision_mask = 0xFFFFFFFF & ~GroundLoot.COLLISION_LAYER
	var excluded: Array[RID] = projectile.excluded_rids
	var rewind := float(projectile.get("rewind_ticks", 0.0))
	if rewind <= 0.0:
		query.exclude = excluded
		return get_world_3d().direct_space_state.intersect_ray(query)
	query.exclude = excluded + history.get_rids()
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var reach: Vector3 = hit.position if not hit.is_empty() else to
	var actor_hit := history.intersect(from, reach, float(history.latest_tick) - rewind, excluded)
	return actor_hit if not actor_hit.is_empty() else hit


func simulate_projectiles(delta: float) -> void:
	for projectile_id in active_projectiles.keys():
		if not active_projectiles.has(projectile_id):
			continue
		var projectile: Dictionary = active_projectiles[projectile_id]
		var velocity: Vector3 = apply_gravity(
			projectile.velocity,
			float(projectile.gravity_scale),
			delta
		)
		var start_position: Vector3 = projectile.position
		var displacement := velocity * delta
		var remaining_range := float(projectile.maximum_range) - float(projectile.distance_travelled)
		if displacement.length() > remaining_range:
			displacement = displacement.normalized() * remaining_range
		var end_position := start_position + displacement
		var hit := find_projectile_hit(projectile, start_position, end_position)
		if hit.is_empty():
			projectile.position = end_position
			projectile.velocity = velocity
			projectile.distance_travelled = float(projectile.distance_travelled) + displacement.length()
			active_projectiles[projectile_id] = projectile
			if is_range_spent(float(projectile.distance_travelled), float(projectile.maximum_range)):
				projectile_expired.rpc(projectile_id)
				remove_projectile(projectile_id)
			continue

		var impact_position: Vector3 = hit.position
		var impact_normal: Vector3 = hit.normal
		var impact_kind := get_impact_kind(hit.collider)
		show_impact_effect(impact_position, impact_normal, impact_kind)
		show_impact_effect_for_peers.rpc(impact_position, impact_normal, impact_kind)
		projectile.distance_travelled = float(projectile.distance_travelled) + start_position.distance_to(impact_position)
		projectile.position = impact_position
		projectile.velocity = velocity
		active_projectiles[projectile_id] = projectile
		# Read before the hit: the hit wears down the armor that decides it.
		var penetration := float(projectile.penetration)
		var exit_penetration := combat_service.get_exit_penetration(hit.collider, penetration)
		# Also before the hit: a killed body leaves its owner.
		var hitbox := hit.collider as Node3D
		var target := combat_service.resolve_hitbox_target(hitbox) if hitbox != null else null
		if combat_service.apply_projectile_hit(
			hit.collider,
			projectile.bullet,
			float(projectile.damage_scale),
			int(projectile.owner_peer_id),
			penetration,
			str(projectile.get("source", ""))
		):
			confirm_hit(int(projectile.owner_peer_id), target)
			if exit_penetration > 0.0 and not is_range_spent(float(projectile.distance_travelled), float(projectile.maximum_range)):
				# Through the body, slower and weaker by the penetration it cost, and never into
				# the same actor again.
				var retained := exit_penetration / penetration
				projectile.penetration = exit_penetration
				projectile.damage_scale = float(projectile.damage_scale) * retained
				projectile.velocity = velocity * retained
				var excluded: Array[RID] = projectile.excluded_rids
				excluded.append_array(combat_service.get_actor_collision_rids(hit.collider))
				projectile.excluded_rids = excluded
				active_projectiles[projectile_id] = projectile
				projectile_slowed.rpc(projectile_id, impact_position, projectile.velocity)
				update_projectile_visual_ricochet(projectile_id, impact_position, projectile.velocity)
				continue
			projectile_impacted.rpc(projectile_id, impact_position)
			projectile_impact.emit(projectile_id, impact_position)
			remove_projectile(projectile_id)
			continue
		if is_range_spent(float(projectile.distance_travelled), float(projectile.maximum_range)):
			projectile_expired.rpc(projectile_id)
			remove_projectile(projectile_id)
			continue

		if can_ricochet(projectile, velocity, impact_normal):
			projectile.ricochets = int(projectile.ricochets) + 1
			projectile.damage_scale = (
				float(projectile.damage_scale) * projectile.bullet.definition.ricochet_damage_retention
			)
			var retained_velocity := calculate_ricochet_velocity(
				velocity,
				impact_normal,
				projectile.bullet.definition.ricochet_speed_retention
			)
			projectile.position = impact_position + impact_normal * SURFACE_OFFSET
			projectile.velocity = retained_velocity
			active_projectiles[projectile_id] = projectile
			projectile_ricocheted.rpc(projectile_id, projectile.position, retained_velocity)
			update_projectile_visual_ricochet(projectile_id, projectile.position, retained_velocity)
		else:
			projectile_impacted.rpc(projectile_id, impact_position)
			projectile_impact.emit(projectile_id, impact_position)
			remove_projectile(projectile_id)


func can_ricochet(projectile: Dictionary, velocity: Vector3, surface_normal: Vector3) -> bool:
	var bullet_definition: BulletDefinition = projectile.bullet.definition
	if int(projectile.ricochets) >= bullet_definition.maximum_ricochets:
		return false
	if bullet_definition.ricochet_chance <= 0.0:
		return false
	var incidence := absf(velocity.normalized().dot(surface_normal))
	return incidence <= MIN_RICOCHET_INCIDENCE and random.randf() <= bullet_definition.ricochet_chance


func update_projectile_visuals(delta: float) -> void:
	for projectile_id in projectile_visuals.keys():
		if not projectile_visuals.has(projectile_id):
			continue
		var visual_state: Dictionary = projectile_visuals[projectile_id]
		var previous_position: Vector3 = visual_state.position
		var velocity: Vector3 = apply_gravity(
			visual_state.velocity,
			float(visual_state.gravity_scale),
			delta
		)
		var displacement := velocity * delta
		var remaining_range := float(visual_state.maximum_range) - float(visual_state.distance_travelled)
		if displacement.length() > remaining_range:
			displacement = displacement.normalized() * remaining_range
		var visual_position := previous_position + displacement
		visual_state.position = visual_position
		visual_state.velocity = velocity
		visual_state.distance_travelled = float(visual_state.distance_travelled) + displacement.length()
		projectile_visuals[projectile_id] = visual_state
		var visual: Node3D = visual_state.visual
		visual.global_position = visual_position
		if velocity.length_squared() > 0.0001:
			visual.look_at(visual_position + velocity.normalized(), Vector3.UP)
		extend_debug_trail(visual_state.get("trail") as MeshInstance3D, visual_position)
		check_for_bullet_whizz(projectile_id, visual_state, previous_position, visual_position)
		if is_range_spent(float(visual_state.distance_travelled), float(visual_state.maximum_range)):
			remove_projectile_visual(projectile_id)


func check_for_bullet_whizz(
	projectile_id: int,
	visual_state: Dictionary,
	start_position: Vector3,
	end_position: Vector3
) -> void:
	if bool(visual_state.whizz_played) or int(visual_state.owner_peer_id) == multiplayer.get_unique_id():
		return
	var local_player := players.get_player(multiplayer.get_unique_id())
	if local_player == null:
		return
	var segment := end_position - start_position
	var segment_length_squared := segment.length_squared()
	if segment_length_squared <= 0.0001:
		return
	var closest_point := start_position + segment * clampf(
		(local_player.global_position - start_position).dot(segment) / segment_length_squared,
		0.0,
		1.0
	)
	if local_player.global_position.distance_to(closest_point) <= WHIZZ_DISTANCE:
		visual_state.whizz_played = true
		projectile_visuals[projectile_id] = visual_state
		var bullet_velocity: Vector3 = visual_state.velocity
		bullet_whizzed.emit(projectile_id, closest_point, bullet_velocity.length())
		play_bullet_whizz(closest_point)


func play_bullet_whizz(pass_position: Vector3) -> void:
	if BULLET_WHIZZ_STREAMS.is_empty():
		return
	var audio_player := AudioStreamPlayer3D.new()
	audio_player.stream = BULLET_WHIZZ_STREAMS[random.randi_range(0, BULLET_WHIZZ_STREAMS.size() - 1)]
	audio_player.pitch_scale = random.randf_range(WHIZZ_MIN_PITCH_SCALE, WHIZZ_MAX_PITCH_SCALE)
	audio_player.volume_db = random.randf_range(WHIZZ_MIN_VOLUME_DB, WHIZZ_MAX_VOLUME_DB)
	audio_player.max_distance = 24.0
	add_child(audio_player)
	audio_player.global_position = pass_position
	audio_player.finished.connect(audio_player.queue_free)
	audio_player.play()


func create_projectile_visual(
	projectile_id: int,
	owner_peer_id: int,
	origin: Vector3,
	velocity: Vector3,
	gravity_scale: float,
	maximum_range: float,
	client_shot_id: int = 0
) -> void:
	if projectile_visuals.has(projectile_id):
		return
	var visual := PROJECTILE_VISUAL_SCENE.instantiate() as Node3D
	if visual == null:
		return
	add_child(visual)
	visual.global_position = origin
	if velocity.length_squared() > 0.0001:
		visual.look_at(origin + velocity.normalized(), Vector3.UP)
	projectile_visuals[projectile_id] = {
		"owner_peer_id": owner_peer_id,
		"position": origin,
		"velocity": velocity,
		"gravity_scale": gravity_scale,
		"maximum_range": maximum_range,
		"distance_travelled": 0.0,
		"whizz_played": false,
		"client_shot_id": client_shot_id,
		"visual": visual,
		"trail": create_debug_trail(origin) if is_debug_projectiles_on() else null
	}


func create_predicted_projectile_visual(
	client_shot_id: int,
	owner_peer_id: int,
	origin: Vector3,
	velocity: Vector3,
	gravity_scale: float,
	maximum_range: float,
	pellet_index: int = 0
) -> void:
	var prediction_key := get_prediction_key(client_shot_id, pellet_index)
	if prediction_key <= 0 or predicted_visuals_by_shot.has(prediction_key):
		return
	var predicted_visual_id := next_predicted_visual_id
	next_predicted_visual_id -= 1
	create_projectile_visual(
		predicted_visual_id,
		owner_peer_id,
		origin,
		velocity,
		gravity_scale,
		maximum_range,
		prediction_key
	)
	if projectile_visuals.has(predicted_visual_id):
		predicted_visuals_by_shot[prediction_key] = predicted_visual_id


## One key per predicted projectile: its shot and, for multi-projectile shots, its pellet.
static func get_prediction_key(client_shot_id: int, pellet_index: int = 0) -> int:
	if client_shot_id <= 0 or pellet_index < 0 or pellet_index >= MAX_PELLETS_PER_SHOT:
		return 0
	return client_shot_id * MAX_PELLETS_PER_SHOT + pellet_index


func confirm_predicted_projectile_visual(
	client_shot_id: int,
	projectile_id: int,
	owner_peer_id: int,
	velocity: Vector3,
	gravity_scale: float,
	maximum_range: float,
	pellet_index: int = 0
) -> bool:
	var prediction_key := get_prediction_key(client_shot_id, pellet_index)
	if not predicted_visuals_by_shot.has(prediction_key):
		return false
	var predicted_visual_id: int = predicted_visuals_by_shot[prediction_key]
	predicted_visuals_by_shot.erase(prediction_key)
	if not projectile_visuals.has(predicted_visual_id):
		return false
	var visual_state: Dictionary = projectile_visuals[predicted_visual_id]
	projectile_visuals.erase(predicted_visual_id)
	visual_state.owner_peer_id = owner_peer_id
	visual_state.velocity = velocity
	visual_state.gravity_scale = gravity_scale
	visual_state.maximum_range = maximum_range
	visual_state.client_shot_id = 0
	projectile_visuals[projectile_id] = visual_state
	var visual: Node3D = visual_state.visual
	if velocity.length_squared() > 0.0001:
		visual.look_at(visual.global_position + velocity.normalized(), Vector3.UP)
	return true


## Removes every predicted projectile of a shot the server refused (all its pellets).
func reject_predicted_projectile_visual(client_shot_id: int) -> void:
	for pellet_index in range(MAX_PELLETS_PER_SHOT):
		var prediction_key := get_prediction_key(client_shot_id, pellet_index)
		if not predicted_visuals_by_shot.has(prediction_key):
			continue
		var predicted_visual_id: int = predicted_visuals_by_shot[prediction_key]
		predicted_visuals_by_shot.erase(prediction_key)
		remove_projectile_visual(predicted_visual_id)


func update_projectile_visual_ricochet(projectile_id: int, ricochet_position: Vector3, velocity: Vector3) -> void:
	if not projectile_visuals.has(projectile_id):
		return
	var visual_state: Dictionary = projectile_visuals[projectile_id]
	visual_state.position = ricochet_position
	visual_state.velocity = velocity
	visual_state.whizz_played = false
	projectile_visuals[projectile_id] = visual_state
	var visual: Node3D = visual_state.visual
	visual.global_position = ricochet_position
	if velocity.length_squared() > 0.0001:
		visual.look_at(ricochet_position + velocity.normalized(), Vector3.UP)


func remove_projectile(projectile_id: int) -> void:
	active_projectiles.erase(projectile_id)
	remove_projectile_visual(projectile_id)


func remove_projectile_visual(projectile_id: int) -> void:
	if not projectile_visuals.has(projectile_id):
		return
	var visual_state: Dictionary = projectile_visuals[projectile_id]
	var client_shot_id := int(visual_state.get("client_shot_id", 0))
	if client_shot_id > 0:
		predicted_visuals_by_shot.erase(client_shot_id)
	var visual: Node3D = visual_state.visual
	if is_instance_valid(visual):
		visual.queue_free()
	var trail := visual_state.get("trail") as MeshInstance3D
	if is_instance_valid(trail):
		free_after_debug_lifetime(trail)
	projectile_visuals.erase(projectile_id)


# --- Debug trails ------------------------------------------------------------------------------

func is_debug_projectiles_on() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	var director := get_node_or_null("/root/GameRoot/MatchDirector") as MatchDirector
	return director != null and director.is_debug_projectiles_on()


static func create_debug_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = DEBUG_COLOR
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


## A red line that follows one bullet. Its points live in the "points" meta.
func create_debug_trail(origin: Vector3) -> MeshInstance3D:
	var trail := MeshInstance3D.new()
	trail.name = "DebugTrail"
	trail.top_level = true
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	trail.mesh = ImmediateMesh.new()
	trail.material_override = create_debug_material()
	trail.set_meta("points", PackedVector3Array([origin]))
	add_child(trail)
	trail.global_transform = Transform3D.IDENTITY
	return trail


func extend_debug_trail(trail: MeshInstance3D, point: Vector3) -> void:
	if not is_instance_valid(trail):
		return
	var points: PackedVector3Array = trail.get_meta("points")
	points.append(point)
	trail.set_meta("points", points)
	var mesh := trail.mesh as ImmediateMesh
	mesh.clear_surfaces()
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for trail_point in points:
		mesh.surface_add_vertex(trail_point)
	mesh.surface_end()


## A small red sphere where a bullet hit.
func create_debug_impact_sphere(impact_position: Vector3) -> MeshInstance3D:
	var marker := MeshInstance3D.new()
	marker.name = "DebugImpact"
	var sphere := SphereMesh.new()
	sphere.radius = DEBUG_SPHERE_RADIUS
	sphere.height = DEBUG_SPHERE_RADIUS * 2.0
	marker.mesh = sphere
	marker.material_override = create_debug_material()
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	marker.top_level = true
	add_child(marker)
	marker.global_position = impact_position
	free_after_debug_lifetime(marker)
	return marker


func free_after_debug_lifetime(node: Node) -> void:
	get_tree().create_timer(DEBUG_LIFETIME).timeout.connect(func() -> void:
		if is_instance_valid(node):
			node.queue_free()
	)


static func is_range_spent(distance_travelled: float, maximum_range: float) -> bool:
	return distance_travelled >= maximum_range - RANGE_EPSILON


static func apply_gravity(velocity: Vector3, gravity_scale: float, delta: float) -> Vector3:
	return velocity + Vector3.DOWN * STANDARD_GRAVITY * gravity_scale * delta


static func calculate_ricochet_velocity(
	velocity: Vector3,
	surface_normal: Vector3,
	speed_retention: float
) -> Vector3:
	return velocity.bounce(surface_normal) * maxf(speed_retention, 0.0)


@rpc("authority", "call_remote", "reliable")
func projectile_fired(
	projectile_id: int,
	owner_peer_id: int,
	origin: Vector3,
	velocity: Vector3,
	gravity_scale: float,
	maximum_range: float,
	client_shot_id: int,
	pellet_index: int = 0
) -> void:
	if not multiplayer.is_server():
		var visual_origin := origin
		var visual_velocity := velocity
		if owner_peer_id != multiplayer.get_unique_id():
			var shooter := players.get_player(owner_peer_id)
			if shooter != null:
				if shooter.has_method("play_recoil_animation"):
					shooter.call("play_recoil_animation")
				var held_weapon: Firearm = shooter.call("get_equipped_weapon") if shooter.has_method("get_equipped_weapon") else null
				if held_weapon != null and held_weapon.muzzle != null:
					visual_origin = held_weapon.muzzle.global_position
					var visible_muzzle_direction := -held_weapon.muzzle.global_transform.basis.z.normalized()
					visual_velocity = visible_muzzle_direction * velocity.length()
		if (
			owner_peer_id == multiplayer.get_unique_id()
			and client_shot_id > 0
			and confirm_predicted_projectile_visual(
				client_shot_id,
				projectile_id,
				owner_peer_id,
				velocity,
				gravity_scale,
				maximum_range,
				pellet_index
			)
		):
			return
		create_projectile_visual(
			projectile_id,
			owner_peer_id,
			visual_origin,
			visual_velocity,
			gravity_scale,
			maximum_range
		)


## Server: tells the shooter that their bullet hurt this player or bot.
func confirm_hit(owner_peer_id: int, target: Node3D) -> void:
	var target_state := target.get_node_or_null("State") as PlayerState if target != null else null
	var is_kill := target_state != null and target_state.status == PlayerState.LifeStatus.ELIMINATED
	if owner_peer_id == multiplayer.get_unique_id():
		show_hit_confirmed(is_kill)
	elif owner_peer_id in multiplayer.get_peers():
		show_hit_confirmed.rpc_id(owner_peer_id, is_kill)


@rpc("authority", "call_remote", "reliable")
func show_hit_confirmed(is_kill: bool) -> void:
	hit_confirmed.emit(is_kill)


## Server: a client's shot that didn't count, and why.
func log_refused_shot(peer_id: int, weapon_name: String, reason: ShotLog.Refusal) -> void:
	var session := get_node_or_null("/root/NetworkSession")
	var network := str(session.call("describe_peer_connection", peer_id)) if session != null else "ping unknown"
	shot_log.count_refusal(peer_id, weapon_name, reason, network, Time.get_ticks_msec())


@rpc("authority", "call_remote", "reliable")
func reject_client_shot(client_shot_id: int) -> void:
	if not multiplayer.is_server():
		reject_predicted_projectile_visual(client_shot_id)


## A bullet went through a body and flies on slower.
@rpc("authority", "call_remote", "reliable")
func projectile_slowed(projectile_id: int, exit_position: Vector3, velocity: Vector3) -> void:
	if not multiplayer.is_server():
		update_projectile_visual_ricochet(projectile_id, exit_position, velocity)


@rpc("authority", "call_remote", "reliable")
func projectile_ricocheted(projectile_id: int, ricochet_position: Vector3, velocity: Vector3) -> void:
	if not multiplayer.is_server():
		update_projectile_visual_ricochet(projectile_id, ricochet_position, velocity)


@rpc("authority", "call_remote", "reliable")
func projectile_impacted(projectile_id: int, impact_position: Vector3) -> void:
	if multiplayer.is_server():
		return
	projectile_impact.emit(projectile_id, impact_position)
	remove_projectile_visual(projectile_id)


## Players' body-part hitboxes and bots bleed; anything else throws sparks and dust.
static func get_impact_kind(collider: Object) -> int:
	var node := collider as Node
	if node == null:
		return ParticleEffects.ImpactKind.SURFACE
	if node.is_in_group("player_hitboxes") or node.is_in_group("head_hitboxes") or node.is_in_group("bots"):
		return ParticleEffects.ImpactKind.FLESH
	return ParticleEffects.ImpactKind.SURFACE


func show_impact_effect(impact_position: Vector3, impact_normal: Vector3, impact_kind: int) -> void:
	if not impact_position.is_finite() or not impact_normal.is_finite():
		return
	ParticleEffects.spawn_impact(self, impact_position, impact_normal, impact_kind)
	if is_debug_projectiles_on():
		create_debug_impact_sphere(impact_position)


@rpc("authority", "call_remote", "unreliable")
func show_impact_effect_for_peers(impact_position: Vector3, impact_normal: Vector3, impact_kind: int) -> void:
	if not multiplayer.is_server():
		show_impact_effect(impact_position, impact_normal, impact_kind)


@rpc("authority", "call_remote", "reliable")
func projectile_expired(projectile_id: int) -> void:
	if not multiplayer.is_server():
		remove_projectile_visual(projectile_id)
