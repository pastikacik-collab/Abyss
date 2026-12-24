class_name LootCrate
extends StaticBody3D
## A crate in the world with a spatial container inside ("Storage"). Players open it with F;
## only one player at a time may edit it (the InventoryService holds that lease), and only that
## player is sent its contents.

const MODEL: PackedScene = preload("res://assets/Large Props/supply_crate_1_1_empty.glb")

@export var display_name: String = "Supply crate"
@export var storage_size_cm: Vector2 = Vector2(60.0, 40.0)
## Gets new random contents (RandomLoot) every round.
@export var random_loot: bool = false

var storage: SpatialContainer


func _ready() -> void:
	add_to_group("loot_crates")
	storage = SpatialContainer.new()
	storage.name = "Storage"
	storage.size_cm = storage_size_cm
	# Nobody sees the contents until someone opens it.
	storage.viewer_peer_id = 0
	add_child(storage)
	var model := MODEL.instantiate() as Node3D
	model.name = "Model"
	add_child(model)
	var bounds := get_model_bounds(model)
	var shape := BoxShape3D.new()
	shape.size = bounds.size if bounds.size.length() > 0.01 else Vector3(0.8, 0.6, 0.6)
	var collision := CollisionShape3D.new()
	collision.name = "Shape"
	collision.shape = shape
	collision.position = bounds.get_center() if bounds.size.length() > 0.01 else Vector3(0.0, 0.3, 0.0)
	add_child(collision)


## The crate's id in network messages: its node name.
func get_crate_id() -> String:
	return String(name)


static func get_model_bounds(model: Node3D) -> AABB:
	var bounds := AABB()
	var first := true
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_node := node as MeshInstance3D
		var local := model.global_transform.affine_inverse() * mesh_node.global_transform if mesh_node.is_inside_tree() else get_relative_transform(model, mesh_node)
		var box := local * mesh_node.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
	return bounds


static func get_relative_transform(ancestor: Node3D, node: Node3D) -> Transform3D:
	var result := Transform3D.IDENTITY
	var current: Node = node
	while current != null and current != ancestor:
		if current is Node3D:
			result = (current as Node3D).transform * result
		current = current.get_parent()
	return result
