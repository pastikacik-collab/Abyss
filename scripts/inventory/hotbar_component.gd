class_name HotbarComponent
extends Node
## Fixed number of quick-access slots, each holding one item id ("" = empty) and a stack count,
## plus the selected slot.

signal slots_changed(slots: Array[String])
signal selected_slot_changed(index: int)

@export_range(1, 10) var slot_count: int = 5

var slots: Array[String] = []
var slot_counts: Array[int] = []
var selected_slot: int = 0


func _init() -> void:
	resize_slots()


func _ready() -> void:
	resize_slots()


func resize_slots() -> void:
	var previous_size: int = slots.size()
	slots.resize(slot_count)
	slot_counts.resize(slot_count)
	for index in range(previous_size, slot_count):
		slots[index] = ""
		slot_counts[index] = 0
	selected_slot = clampi(selected_slot, 0, slot_count - 1)


func is_valid_slot(index: int) -> bool:
	return index >= 0 and index < slots.size()


func set_slot(index: int, item_id: String, count: int = 1) -> bool:
	if not is_valid_slot(index) or item_id.is_empty() or count <= 0:
		return false
	if slots[index] == item_id and slot_counts[index] == count:
		return false
	slots[index] = item_id
	slot_counts[index] = count
	slots_changed.emit(get_slots_snapshot())
	return true


func clear_slot(index: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	slots[index] = ""
	slot_counts[index] = 0
	slots_changed.emit(get_slots_snapshot())
	return true


## Sets a slot's stack size. A count of 0 or less empties the slot.
func set_slot_count(index: int, count: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	if count <= 0:
		return clear_slot(index)
	if slot_counts[index] == count:
		return false
	slot_counts[index] = count
	slots_changed.emit(get_slots_snapshot())
	return true


## Takes one item from a slot. Returns false when the slot is empty.
func consume_from_slot(index: int) -> bool:
	if not is_valid_slot(index) or slots[index].is_empty():
		return false
	return set_slot_count(index, slot_counts[index] - 1)


## Places the item in the first empty slot. Returns the slot index, or -1 when full.
func add_item(item_id: String, count: int = 1) -> int:
	if item_id.is_empty() or count <= 0:
		return -1
	var index: int = slots.find("")
	if index == -1:
		return -1
	set_slot(index, item_id, count)
	return index


func get_slot_item(index: int) -> String:
	return slots[index] if is_valid_slot(index) else ""


func get_slot_count(index: int) -> int:
	return slot_counts[index] if is_valid_slot(index) else 0


func select_slot(index: int) -> bool:
	if not is_valid_slot(index) or index == selected_slot:
		return false
	selected_slot = index
	selected_slot_changed.emit(selected_slot)
	return true


func get_selected_item() -> String:
	return get_slot_item(selected_slot)


func get_selected_count() -> int:
	return get_slot_count(selected_slot)


func get_slots_snapshot() -> Array[String]:
	return slots.duplicate()
