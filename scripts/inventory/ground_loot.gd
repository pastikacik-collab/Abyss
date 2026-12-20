class_name GroundLoot
extends Area3D
## One item lying on the ground, drawn as the dropped_box model. The server's LootService owns
## the record; this node is only what players see and aim at. It's an area on its own physics
## layer, so the interaction ray finds it while bullets, grenades and players pass through.
##
## The box scene is a RigidBody3D; only its mesh and collision shape are used here, so the box
## never moves on its own and every peer shows it in the same place.

## Physics layer 9: loot only. Projectile rays leave it out of their mask.
const COLLISION_LAYER := 1 << 8
const BOX_SCENE: PackedScene = preload("res://scenes/items/dropped_box.tscn")
## Height of the box model; its origin is at the bottom, so it sits on the loot position.
const HEIGHT := 0.73
const JUMP_HEIGHT := 0.3
const JUMP_SECONDS := 0.35

var loot_id: int = 0
var item_id: String = ""
var instance_id: int = 0

## Holds the box mesh; the jump moves this, not the collision shape.
var visual: Node3D
var jump_tween: Tween


func _ready() -> void:
	collision_layer = COLLISION_LAYER
	collision_mask = 0
	monitoring = false
	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	var box := BOX_SCENE.instantiate()
	for child in box.get_children():
		box.remove_child(child)
		# It belonged to the box scene; it's part of this node now.
		child.owner = null
		if child is CollisionShape3D:
			child.name = "Shape"
			add_child(child)
		else:
			visual.add_child(child)
	box.free()


func get_display_name() -> String:
	var item := ItemRegistry.get_item(item_id)
	return item.display_name if item != null and not item.display_name.is_empty() else item_id


## A failed pickup: the box hops up and lands again. Visual only.
func play_jump() -> void:
	if visual == null:
		return
	if jump_tween != null and jump_tween.is_valid():
		jump_tween.kill()
	visual.position.y = 0.0
	jump_tween = create_tween()
	jump_tween.tween_property(visual, "position:y", JUMP_HEIGHT, JUMP_SECONDS * 0.4) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	jump_tween.tween_property(visual, "position:y", 0.0, JUMP_SECONDS * 0.6) \
		.set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
