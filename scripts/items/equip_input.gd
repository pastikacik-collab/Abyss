class_name EquipInput
extends RefCounted
## One frame of the owning player's held-item input, read once by the EquipmentController and
## handed to whatever is equipped. Left click = primary, right click = secondary.

var primary_down: bool = false
var primary_pressed: bool = false
var secondary_down: bool = false
var secondary_pressed: bool = false
var reload_pressed: bool = false
