class_name ParticleEffects
extends RefCounted
## Spawns the one-shot effect scenes in scenes/effects/. Edit the effects in those scenes; this
## only places them. Cosmetic only: nothing is spawned on a headless server.

enum ImpactKind { SURFACE, FLESH }

const EXPLOSION_SCENE: PackedScene = preload("res://scenes/effects/explosion.tscn")
const SURFACE_IMPACT_SCENE: PackedScene = preload("res://scenes/effects/surface_impact.tscn")
const FLESH_IMPACT_SCENE: PackedScene = preload("res://scenes/effects/flesh_impact.tscn")
## The explosion scene is authored for a blast of this radius; others are scaled to match.
const EXPLOSION_SCENE_RADIUS := 1.0


static func can_show() -> bool:
	return DisplayServer.get_name() != "headless"


## Grenade blast at `center`, scaled to `radius`.
static func spawn_explosion(parent: Node, center: Vector3, radius: float) -> Node3D:
	if not can_show():
		return null
	var effect := spawn_scene(EXPLOSION_SCENE, parent, center, Vector3.UP)
	if effect != null and radius > 0.0 and not is_equal_approx(radius, EXPLOSION_SCENE_RADIUS):
		effect.scale = Vector3.ONE * (radius / EXPLOSION_SCENE_RADIUS)
	return effect


## Bullet or fragment hit. `normal` points out of the surface that was hit.
static func spawn_impact(parent: Node, point: Vector3, normal: Vector3, kind: int) -> Node3D:
	if not can_show():
		return null
	return spawn_scene(get_impact_scene(kind), parent, point, normal)


## A lasting smoke cloud from `scene` (a SmokeCloud) that pours out for `seconds` and follows
## `follow_target` while it exists.
static func spawn_smoke(scene: PackedScene, parent: Node, point: Vector3, seconds: float, follow_target: Node3D = null) -> Node3D:
	if not can_show() or scene == null or parent == null or not point.is_finite():
		return null
	var cloud := scene.instantiate() as Node3D
	if cloud == null:
		return null
	cloud.top_level = true
	cloud.position = point
	cloud.set("duration", maxf(seconds, 0.5))
	cloud.set("follow_target", follow_target)
	parent.add_child(cloud)
	return cloud


static func get_impact_scene(kind: int) -> PackedScene:
	return FLESH_IMPACT_SCENE if kind == ImpactKind.FLESH else SURFACE_IMPACT_SCENE


## Instances an effect scene as a top-level node at `point`, its +Y axis along `up_direction`.
## The scene's OneShotEffect root plays it and frees it when done.
static func spawn_scene(scene: PackedScene, parent: Node, point: Vector3, up_direction: Vector3) -> Node3D:
	if scene == null or parent == null or not point.is_finite():
		return null
	var effect := scene.instantiate() as Node3D
	if effect == null:
		return null
	# Top-level, so its own transform is its world transform: place it before it starts playing.
	effect.top_level = true
	effect.transform = Transform3D(basis_with_up(up_direction), point)
	parent.add_child(effect)
	return effect


static func basis_with_up(up_direction: Vector3) -> Basis:
	var up := up_direction.normalized() if up_direction.length_squared() > 0.0001 else Vector3.UP
	var helper_axis := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT
	var x_axis := helper_axis.cross(up).normalized()
	var z_axis := x_axis.cross(up).normalized()
	return Basis(x_axis, up, z_axis)
