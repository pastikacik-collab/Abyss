class_name SpatialItem
extends RefCounted
## One item placed in a spatial container (the backpack): which item, how many, its state, and
## where it lies. Positions are whole millimetres and rotations whole tenths of a degree, so the
## client and the server compare exactly the same numbers.
##
## Container space is a side view in centimetres: x to the right, y up from the container's
## bottom edge. `position_mm` is the item's centre; `rotation_ddeg` turns it counter-clockwise.

const DEFAULT_SIZE_CM := Vector2(10.0, 10.0)
const FULL_TURN_DDEG := 3600

var instance_id: int = 0
var item_id: String = ""
var count: int = 1
var state: Dictionary = {}
var position_mm: Vector2i = Vector2i.ZERO
var rotation_ddeg: int = 0


func _init(
	item_instance_id: int = 0,
	item_item_id: String = "",
	item_count: int = 1,
	item_state: Dictionary = {},
	item_position_mm: Vector2i = Vector2i.ZERO,
	item_rotation_ddeg: int = 0
) -> void:
	instance_id = item_instance_id
	item_id = item_item_id
	count = item_count
	state = item_state.duplicate(true)
	position_mm = item_position_mm
	rotation_ddeg = normalize_rotation(item_rotation_ddeg)


static func size_of(definition_id: String) -> Vector2:
	var definition := ItemRegistry.get_item(definition_id)
	return definition.size_cm if definition != null else DEFAULT_SIZE_CM


func get_size_cm() -> Vector2:
	return size_of(item_id)


func get_center_cm() -> Vector2:
	return Vector2(position_mm) / 10.0


## Counter-clockwise, in radians.
func get_angle() -> float:
	return deg_to_rad(rotation_ddeg / 10.0)


func get_corners() -> PackedVector2Array:
	return SpatialGeometry.corners(get_center_cm(), get_size_cm(), get_angle())


func set_transform_cm(center_cm: Vector2, angle: float) -> void:
	position_mm = quantize_position(center_cm)
	rotation_ddeg = quantize_rotation(angle)


func copy() -> SpatialItem:
	return SpatialItem.new(instance_id, item_id, count, state, position_mm, rotation_ddeg)


func same_placement(other: SpatialItem) -> bool:
	return other != null and position_mm == other.position_mm and rotation_ddeg == other.rotation_ddeg


func to_dictionary() -> Dictionary:
	return {
		"instance_id": instance_id,
		"item_id": item_id,
		"count": count,
		"state": state.duplicate(true),
		"x": position_mm.x,
		"y": position_mm.y,
		"rot": rotation_ddeg,
	}


static func from_dictionary(data: Dictionary) -> SpatialItem:
	return SpatialItem.new(
		int(data.get("instance_id", 0)),
		str(data.get("item_id", "")),
		int(data.get("count", 1)),
		data.get("state", {}),
		Vector2i(int(data.get("x", 0)), int(data.get("y", 0))),
		int(data.get("rot", 0))
	)


static func quantize_position(center_cm: Vector2) -> Vector2i:
	return Vector2i(roundi(center_cm.x * 10.0), roundi(center_cm.y * 10.0))


static func quantize_rotation(angle: float) -> int:
	return normalize_rotation(roundi(rad_to_deg(angle) * 10.0))


static func normalize_rotation(ddeg: int) -> int:
	return posmod(ddeg, FULL_TURN_DDEG)
