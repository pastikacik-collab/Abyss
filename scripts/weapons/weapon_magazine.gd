class_name WeaponMagazine
extends RefCounted
## A physical magazine stores individual bullet instances in firing order.

var capacity: int
var rounds: Array[BulletInstance] = []
var next_serial_number := 1


func _init(magazine_capacity: int = 30) -> void:
	capacity = maxi(magazine_capacity, 0)


func load_round(bullet_definition: BulletDefinition) -> bool:
	if bullet_definition == null or rounds.size() >= capacity:
		return false
	rounds.append(BulletInstance.new(bullet_definition, next_serial_number))
	next_serial_number += 1
	return true


func take_round() -> BulletInstance:
	if rounds.is_empty():
		return null
	return rounds.pop_back()


func get_round_count() -> int:
	return rounds.size()
