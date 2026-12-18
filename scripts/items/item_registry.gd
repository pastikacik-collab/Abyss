class_name ItemRegistry
extends RefCounted
## Every ItemDefinition in resources/items/, looked up by id. Loaded on first use, so it works
## in the game, the editor and headless tests alike.

const ITEMS_DIRECTORY := "res://resources/items"

static var items: Dictionary[String, ItemDefinition] = {}
static var loaded: bool = false


static func get_item(item_id: String) -> ItemDefinition:
	ensure_loaded()
	return items.get(item_id) as ItemDefinition


static func has_item(item_id: String) -> bool:
	ensure_loaded()
	return items.has(item_id)


## All items, sorted by id so every peer iterates them in the same order.
static func get_all() -> Array[ItemDefinition]:
	ensure_loaded()
	var ids := items.keys()
	ids.sort()
	var result: Array[ItemDefinition] = []
	for item_id in ids:
		result.append(items[item_id])
	return result


static func get_display_name(item_id: String) -> String:
	if item_id.is_empty():
		return ""
	var item := get_item(item_id)
	if item == null or item.display_name.is_empty():
		return item_id
	return item.display_name


static func is_stackable(item_id: String) -> bool:
	var item := get_item(item_id)
	return item != null and item.is_stackable()


static func ensure_loaded() -> void:
	if not loaded:
		load_directory(ITEMS_DIRECTORY)


static func load_directory(directory: String) -> void:
	loaded = true
	for file_name in DirAccess.get_files_at(directory):
		# Exported builds list "x.tres.remap"; the resource still loads by its original path.
		var resource_name := file_name.trim_suffix(".remap")
		if not (resource_name.ends_with(".tres") or resource_name.ends_with(".res")):
			continue
		var item := load(directory.path_join(resource_name)) as ItemDefinition
		if item == null:
			continue
		if item.id.is_empty():
			push_error("Item %s has no id" % resource_name)
			continue
		if items.has(item.id):
			push_error("Duplicate item id '%s' in %s" % [item.id, resource_name])
			continue
		items[item.id] = item


## Adds an item at runtime (tests, mods). Returns false if the id is empty or already taken.
static func register(item: ItemDefinition) -> bool:
	ensure_loaded()
	if item == null or item.id.is_empty() or items.has(item.id):
		return false
	items[item.id] = item
	return true


static func unregister(item_id: String) -> void:
	items.erase(item_id)
