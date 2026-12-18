class_name HotbarComponent
extends Node
## Fixed number of quick-access slots, each holding one item id ("" = empty), plus the selected slot.

signal slots_changed(slots: Array[String])
signal selected_slot_changed(index: int)

@export_range(1, 10) var slot_count: int = 5

var slots: Array[String] = []
var selected_slot: int = 0


func _init() -> void:
	resize_slots()


func _ready() -> void:
	resize_slots()


func resize_slots() -> void:
	var previous_size: int = slots.size()
	slots.resize(slot_count)
	for index in range(previous_size, slot_count):
		slots[index] = ""
	selected_slot = clampi(selected_slot, 0, slot_count - 1)


func is_valid_slot(index: int) -> bool:
	return index >= 0 and index < slots.size()


func set_slot(index: int, item_id: String) -> bool:
	if not is_valid_slot(index) or item_id.is_empty() or slots[index] == item_id:
		return false
	slots[index] = item_id
	slots_changed.emit(get_slots_snapshot())
	return true


func clear_slot(index: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	slots[index] = ""
	slots_changed.emit(get_slots_snapshot())
	return true


## Places the item in the first empty slot. Returns the slot index, or -1 when full.
func add_item(item_id: String) -> int:
	if item_id.is_empty():
		return -1
	var index: int = slots.find("")
	if index == -1:
		return -1
	set_slot(index, item_id)
	return index


func get_slot_item(index: int) -> String:
	return slots[index] if is_valid_slot(index) else ""


func select_slot(index: int) -> bool:
	if not is_valid_slot(index) or index == selected_slot:
		return false
	selected_slot = index
	selected_slot_changed.emit(selected_slot)
	return true


func get_selected_item() -> String:
	return get_slot_item(selected_slot)


func get_slots_snapshot() -> Array[String]:
	return slots.duplicate()
