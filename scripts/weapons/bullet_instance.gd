class_name BulletInstance
extends RefCounted
## One physical round. Runtime state belongs to this round, not its shared definition.

var definition: BulletDefinition
var serial_number: int


func _init(bullet_definition: BulletDefinition, serial: int) -> void:
	definition = bullet_definition
	serial_number = serial
