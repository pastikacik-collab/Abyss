class_name SpatialGeometry
extends RefCounted
## Rotated-rectangle checks for spatial containers, in centimetres. The same functions run on
## the client (to colour the preview) and the server (to accept or reject a layout).

## At least this much of an item's area must lie inside its container.
const MIN_INSIDE_FRACTION := 0.9
## Overlap up to this depth counts as two items touching, not overlapping. Resting
## items sink 1-2 mm into each other in the preview's physics, so this must stay well above that or
## stacks are refused.
const TOUCH_TOLERANCE_CM := 0.5


## The four corners of a w×h rectangle centred on `center`, turned `angle` radians
## counter-clockwise.
static func corners(center: Vector2, size: Vector2, angle: float) -> PackedVector2Array:
	var half := size * 0.5
	var result := PackedVector2Array()
	for local: Vector2 in [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), Vector2(half.x, half.y), Vector2(-half.x, half.y)]:
		result.append(center + local.rotated(angle))
	return result


static func polygon_area(polygon: PackedVector2Array) -> float:
	var twice_area := 0.0
	for index in range(polygon.size()):
		var a := polygon[index]
		var b := polygon[(index + 1) % polygon.size()]
		twice_area += a.x * b.y - b.x * a.y
	return absf(twice_area) * 0.5


static func container_polygon(container_size: Vector2) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2.ZERO, Vector2(container_size.x, 0.0), container_size, Vector2(0.0, container_size.y)
	])


## How much of the polygon's area lies inside the container (0..1).
static func inside_fraction(polygon: PackedVector2Array, container_size: Vector2) -> float:
	var total := polygon_area(polygon)
	if total <= 0.0:
		return 0.0
	var inside := 0.0
	for part in Geometry2D.intersect_polygons(polygon, container_polygon(container_size)):
		inside += polygon_area(part)
	return clampf(inside / total, 0.0, 1.0)


## How deep two convex polygons overlap (separating axis test): 0 when they're apart.
static func penetration_depth(a: PackedVector2Array, b: PackedVector2Array) -> float:
	var smallest := INF
	for polygon in [a, b]:
		for index in range(polygon.size()):
			var edge: Vector2 = polygon[(index + 1) % polygon.size()] - polygon[index]
			if edge.length_squared() <= 0.0:
				continue
			var axis := Vector2(-edge.y, edge.x).normalized()
			var range_a := project(a, axis)
			var range_b := project(b, axis)
			var overlap := minf(range_a.y, range_b.y) - maxf(range_a.x, range_b.x)
			if overlap <= 0.0:
				return 0.0
			smallest = minf(smallest, overlap)
	return smallest if smallest != INF else 0.0


static func project(polygon: PackedVector2Array, axis: Vector2) -> Vector2:
	var low := INF
	var high := -INF
	for point in polygon:
		var value := point.dot(axis)
		low = minf(low, value)
		high = maxf(high, value)
	return Vector2(low, high)


static func overlaps(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	return penetration_depth(a, b) > TOUCH_TOLERANCE_CM


## Checks a whole layout. Returns "" when it's valid, else why not.
static func validate(items: Array[SpatialItem], container_size: Vector2) -> String:
	var seen: Dictionary[int, bool] = {}
	var shapes: Array[PackedVector2Array] = []
	for item in items:
		if item == null or item.item_id.is_empty() or item.count <= 0:
			return "an item is empty"
		if seen.has(item.instance_id):
			return "item %d is in the layout twice" % item.instance_id
		seen[item.instance_id] = true
		var shape := item.get_corners()
		if inside_fraction(shape, container_size) < MIN_INSIDE_FRACTION:
			return "%s sticks out more than 10%%" % ItemRegistry.get_display_name(item.item_id)
		shapes.append(shape)
	for first in range(shapes.size()):
		for second in range(first + 1, shapes.size()):
			if overlaps(shapes[first], shapes[second]):
				return "%s overlaps %s" % [
					ItemRegistry.get_display_name(items[first].item_id),
					ItemRegistry.get_display_name(items[second].item_id),
				]
	return ""
