class_name SpawnZone
extends Node3D
## One team's spawn area. Its child Marker3Ds are the spawn points. While a team mode runs, a flat
## strip in the colour of the team spawning here marks the area on the ground.

const GROUP := &"spawn_zones"
## How far a random spawn point (for players beyond the markers) stays from the area's edge.
const EDGE_MARGIN := 0.6
const MARKING_ALPHA := 0.35
const DEFAULT_SPAWN_HEIGHT := 1.15

## The team that starts here. At half time the teams swap zones, but this value stays.
@export var team: Team.Id = Team.Id.RED
## Width (x), height (y) and depth (z) of the area.
@export var size: Vector3 = Vector3(12.0, 3.0, 6.0)

var marking: MeshInstance3D
var marking_material: StandardMaterial3D
var spawn_random := RandomNumberGenerator.new()


func _ready() -> void:
	add_to_group(GROUP)
	spawn_random.randomize()
	if DisplayServer.get_name() != "headless":
		build_marking()


func build_marking() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(size.x, size.z)
	marking_material = StandardMaterial3D.new()
	marking_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marking_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	marking_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	marking = MeshInstance3D.new()
	marking.name = "Marking"
	marking.mesh = plane
	marking.material_override = marking_material
	marking.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	marking.visible = false
	add_child(marking)
	set_marking(team, false)
	place_marking_on_ground.call_deferred()


## Drops the marking onto whatever is under the zone's centre, so it sits on the ground.
func place_marking_on_ground() -> void:
	await get_tree().physics_frame
	if not is_inside_tree() or marking == null:
		return
	# From inside the area first, so a ceiling above it isn't taken for the ground.
	var hit := find_ground_below(size.y)
	if hit.is_empty():
		hit = find_ground_below(size.y + 5.0)
	if not hit.is_empty():
		marking.global_position = (hit.position as Vector3) + Vector3.UP * 0.03


func find_ground_below(height: float) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * height, global_position + Vector3.DOWN * 10.0
	)
	return get_world_3d().direct_space_state.intersect_ray(query)


func set_marking(shown_team: int, visible_p: bool) -> void:
	if marking == null:
		return
	var color := Team.get_color(shown_team)
	color.a = MARKING_ALPHA
	marking_material.albedo_color = color
	marking.visible = visible_p and Team.is_playable(shown_team)


func get_spawn_markers() -> Array[Marker3D]:
	var markers: Array[Marker3D] = []
	for child in get_children():
		if child is Marker3D:
			markers.append(child as Marker3D)
	return markers


## count distinct spawn points: the markers in random order, then random points inside the area.
func get_spawn_positions(count: int) -> Array[Vector3]:
	var positions: Array[Vector3] = []
	var markers := get_spawn_markers()
	markers.shuffle()
	var spawn_height := markers[0].position.y if not markers.is_empty() else DEFAULT_SPAWN_HEIGHT
	var half_width := maxf(size.x * 0.5 - EDGE_MARGIN, 0.0)
	var half_depth := maxf(size.z * 0.5 - EDGE_MARGIN, 0.0)
	for index in range(maxi(count, 0)):
		if index < markers.size():
			positions.append(markers[index].global_position)
		else:
			var local_point := Vector3(
				spawn_random.randf_range(-half_width, half_width),
				spawn_height,
				spawn_random.randf_range(-half_depth, half_depth)
			)
			positions.append(global_transform * local_point)
	return positions


func contains_point(world_point: Vector3) -> bool:
	var local_point := global_transform.affine_inverse() * world_point
	return absf(local_point.x) <= size.x * 0.5 and absf(local_point.z) <= size.z * 0.5
