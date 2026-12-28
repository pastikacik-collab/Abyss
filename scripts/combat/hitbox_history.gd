class_name HitboxHistory
extends RefCounted
## Server: where every player and bot, and their hitboxes, were over the last moments. Clients see
## others a little in the past, so a shot is checked against where its shooter saw them
## (lag compensation). Times are physics ticks of the server.

## Ticks kept (0.4 s at 60 per second).
const KEPT_TICKS := 24
## The furthest back a shot is checked (0.25 s at 60 per second). More would be fairer to a slow
## connection, but hits people longer after they have reached cover.
const MAX_REWIND_TICKS := 15.0
## A longer step than this in one tick is a spawn or a teleport: what was before is forgotten.
const TELEPORT_DISTANCE := 2.0
## No part of an actor is further than this from the actor's position.
const ACTOR_REACH := 3.5
## A client this many ticks behind a new state jumps to it instead of catching up.
const MAX_FOLLOW_TICKS := 60.0


class Track:
	var actor: CharacterBody3D
	var colliders: Array[CollisionObject3D] = []
	var rids: Array[RID] = []
	var ticks: Array[int] = []
	var positions: Array[Vector3] = []
	## One entry per tick: the transform of each collider.
	var poses: Array[Array] = []

	func forget() -> void:
		ticks.clear()
		positions.clear()
		poses.clear()


var tracks: Dictionary[int, Track] = {}
var latest_tick: int = 0


## Call once per physics tick, after everyone has moved.
func record(tick: int, actors: Array[CharacterBody3D]) -> void:
	latest_tick = tick
	var present: Dictionary[int, bool] = {}
	for actor in actors:
		var id := actor.get_instance_id()
		present[id] = true
		if not tracks.has(id):
			tracks[id] = create_track(actor)
		var track := tracks[id]
		var position := actor.global_position
		if not track.positions.is_empty() and track.positions[-1].distance_to(position) > TELEPORT_DISTANCE:
			track.forget()
		var pose: Array[Transform3D] = []
		for collider in track.colliders:
			pose.append(collider.global_transform if is_instance_valid(collider) else Transform3D.IDENTITY)
		track.ticks.append(tick)
		track.positions.append(position)
		track.poses.append(pose)
		if track.ticks.size() > KEPT_TICKS:
			track.ticks.pop_front()
			track.positions.pop_front()
			track.poses.pop_front()
	for id: int in tracks.keys():
		if not present.has(id):
			tracks.erase(id)


static func create_track(actor: CharacterBody3D) -> Track:
	var track := Track.new()
	track.actor = actor
	# A bot's body can be hit, a player's (on no layer) can't.
	if actor.collision_layer != 0:
		track.colliders.append(actor)
	for node in actor.find_children("*", "Area3D", true, false):
		if node.is_in_group("player_hitboxes") or node.is_in_group("head_hitboxes"):
			track.colliders.append(node as Area3D)
	for collider in track.colliders:
		track.rids.append(collider.get_rid())
	return track


## Every body and hitbox kept here, for leaving them out of a query of the present.
func get_rids() -> Array[RID]:
	var rids: Array[RID] = []
	for track: Track in tracks.values():
		rids.append_array(track.rids)
	return rids


## How many ticks back to check a shot whose shooter saw the world as it was at view_tick; 0 when
## that is unknown. Bullets fly from the next tick on.
func get_rewind(view_tick: float) -> float:
	if not is_finite(view_tick) or view_tick <= 0.0:
		return 0.0
	return clampf(float(latest_tick + 1) - view_tick, 0.0, MAX_REWIND_TICKS)


## The first body or hitbox on the way at that tick, as PhysicsDirectSpaceState3D.intersect_ray
## gives it; empty when there is none.
func intersect(from: Vector3, to: Vector3, tick: float, excluded: Array[RID]) -> Dictionary:
	var nearest: Dictionary = {}
	var nearest_distance := INF
	for track: Track in tracks.values():
		if track.ticks.is_empty() or not is_instance_valid(track.actor):
			continue
		var after := 0
		while after < track.ticks.size() - 1 and float(track.ticks[after]) < tick:
			after += 1
		var before := maxi(after - 1, 0)
		var weight := 0.0
		if after > before:
			weight = clampf(inverse_lerp(float(track.ticks[before]), float(track.ticks[after]), tick), 0.0, 1.0)
		var position := track.positions[before].lerp(track.positions[after], weight)
		if Geometry3D.get_closest_point_to_segment(position, from, to).distance_to(position) > ACTOR_REACH:
			continue
		for index in range(track.colliders.size()):
			var collider := track.colliders[index]
			if not is_instance_valid(collider) or collider.collision_layer == 0 or excluded.has(track.rids[index]):
				continue
			var earlier: Transform3D = track.poses[before][index]
			var later: Transform3D = track.poses[after][index]
			var hit := intersect_collider(collider, earlier.interpolate_with(later, weight), from, to)
			if hit.is_empty() or from.distance_to(hit.position) >= nearest_distance:
				continue
			nearest_distance = from.distance_to(hit.position)
			hit["collider"] = collider
			hit["rid"] = track.rids[index]
			nearest = hit
	return nearest


## Given a point carried by an actor (a muzzle) as it is now: the place it has recently been at that
## is nearest to `claimed`.
func get_nearest_past_point(actor: Node3D, point: Vector3, claimed: Vector3) -> Vector3:
	var nearest := point
	var track: Track = tracks.get(actor.get_instance_id())
	if track == null or track.positions.is_empty():
		return nearest
	var previous := point
	for index in range(track.positions.size() - 1, -1, -1):
		var past := point + track.positions[index] - actor.global_position
		var candidate := Geometry3D.get_closest_point_to_segment(claimed, previous, past)
		if candidate.distance_squared_to(claimed) < nearest.distance_squared_to(claimed):
			nearest = candidate
		previous = past
	return nearest


# --- Client side -------------------------------------------------------------------------------

## The tick a client shows an actor at. It must follow the ticks of the received states exactly as
## the position follows their positions.
static func follow_tick(shown_tick: float, state_tick: float, weight: float) -> float:
	if shown_tick <= 0.0 or absf(state_tick - shown_tick) > MAX_FOLLOW_TICKS:
		return state_tick
	return lerpf(shown_tick, state_tick, weight)


## The tick at which a client sees the actor it aims nearest to; 0 with nobody in front.
static func get_view_tick(actors: Array[CharacterBody3D], origin: Vector3, direction: Vector3) -> float:
	var best_tick := 0.0
	var best_dot := 0.0
	for actor in actors:
		var tick := float(actor.get("shown_tick")) if "shown_tick" in actor else 0.0
		var dot := (actor.global_position + Vector3.UP - origin).normalized().dot(direction)
		if tick > 0.0 and dot > best_dot:
			best_dot = dot
			best_tick = tick
	return best_tick


# --- Shapes ------------------------------------------------------------------------------------

static func intersect_collider(collider: CollisionObject3D, pose: Transform3D, from: Vector3, to: Vector3) -> Dictionary:
	var nearest: Dictionary = {}
	for node in collider.get_children():
		var part := node as CollisionShape3D
		if part == null or part.disabled or part.shape == null:
			continue
		var shape_pose := pose * part.transform
		var inverse := shape_pose.affine_inverse()
		var start := inverse * from
		var fraction := intersect_shape(part.shape, start, inverse * to)
		if fraction > 1.0 or (not nearest.is_empty() and fraction >= float(nearest.fraction)):
			continue
		var local_point := start.lerp(inverse * to, fraction)
		nearest = {
			"fraction": fraction,
			"position": from.lerp(to, fraction),
			"normal": (shape_pose.basis * get_shape_normal(part.shape, local_point)).normalized(),
		}
	return nearest


## How far along the segment (0 to 1) it enters the shape; INF when it misses it.
static func intersect_shape(shape: Shape3D, from: Vector3, to: Vector3) -> float:
	if shape is SphereShape3D:
		return intersect_sphere(from, to, Vector3.ZERO, (shape as SphereShape3D).radius)
	if shape is BoxShape3D:
		return intersect_box(from, to, (shape as BoxShape3D).size * 0.5)
	if shape is CapsuleShape3D:
		var capsule := shape as CapsuleShape3D
		return intersect_capsule(from, to, capsule.radius, maxf(capsule.height * 0.5 - capsule.radius, 0.0))
	return INF


static func get_shape_normal(shape: Shape3D, point: Vector3) -> Vector3:
	if shape is BoxShape3D:
		var scaled := point / (shape as BoxShape3D).size
		var axis := scaled.abs().max_axis_index()
		var normal := Vector3.ZERO
		normal[axis] = signf(scaled[axis])
		return normal
	if shape is CapsuleShape3D:
		var capsule := shape as CapsuleShape3D
		var half := maxf(capsule.height * 0.5 - capsule.radius, 0.0)
		return (point - Vector3.UP * clampf(point.y, -half, half)).normalized()
	return point.normalized()


static func intersect_sphere(from: Vector3, to: Vector3, center: Vector3, radius: float) -> float:
	var offset := from - center
	var along := to - from
	return solve_entry(along.length_squared(), offset.dot(along), offset.length_squared() - radius * radius)


static func intersect_box(from: Vector3, to: Vector3, half: Vector3) -> float:
	var along := to - from
	var entry := 0.0
	var exit := 1.0
	for axis in range(3):
		if absf(along[axis]) < 0.000001:
			if absf(from[axis]) > half[axis]:
				return INF
			continue
		var first := (-half[axis] - from[axis]) / along[axis]
		var second := (half[axis] - from[axis]) / along[axis]
		entry = maxf(entry, minf(first, second))
		exit = minf(exit, maxf(first, second))
	return entry if entry <= exit else INF


## A capsule along y: a cylinder reaching half_line either way, with a ball on each end.
static func intersect_capsule(from: Vector3, to: Vector3, radius: float, half_line: float) -> float:
	var nearest := minf(
		intersect_sphere(from, to, Vector3.UP * half_line, radius),
		intersect_sphere(from, to, Vector3.DOWN * half_line, radius)
	)
	var offset := Vector2(from.x, from.z)
	var along := Vector2(to.x - from.x, to.z - from.z)
	var side := solve_entry(along.length_squared(), offset.dot(along), offset.length_squared() - radius * radius)
	if side <= 1.0 and absf(lerpf(from.y, to.y, side)) <= half_line:
		nearest = minf(nearest, side)
	return nearest


## The first root in 0..1 of a*t² + 2*b*t + c, 0 when it starts inside (c < 0), else INF.
static func solve_entry(a: float, b: float, c: float) -> float:
	if c <= 0.0:
		return 0.0
	var discriminant := b * b - a * c
	if a < 0.0000001 or discriminant < 0.0:
		return INF
	var root := (-b - sqrt(discriminant)) / a
	return root if root >= 0.0 and root <= 1.0 else INF
