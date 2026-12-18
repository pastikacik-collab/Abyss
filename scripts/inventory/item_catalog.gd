class_name ItemCatalog
extends RefCounted
## Static lookup of item ids to display data. Replace with item resources once items need icons/stats.

const RIFLE_AR15 := "rifle_ar15"

const DISPLAY_NAMES: Dictionary[String, String] = {
	RIFLE_AR15: "AR-15",
}


static func get_display_name(item_id: String) -> String:
	if item_id.is_empty():
		return ""
	return DISPLAY_NAMES.get(item_id, item_id)
