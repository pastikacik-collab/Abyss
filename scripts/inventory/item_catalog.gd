class_name ItemCatalog
extends RefCounted
## Static lookup of item ids to display data. Replace with item resources once items need icons/stats.

const RIFLE_AR15 := "rifle_ar15"
const GRENADE_FRAG := "grenade_frag"
const GRENADE_SMOKE := "grenade_smoke"

const DISPLAY_NAMES: Dictionary[String, String] = {
	RIFLE_AR15: "AR-15",
	GRENADE_FRAG: "Frag",
	GRENADE_SMOKE: "Smoke",
}

## Items that stack in one slot and show a count.
const STACKABLE: Array[String] = [GRENADE_FRAG, GRENADE_SMOKE]


static func get_display_name(item_id: String) -> String:
	if item_id.is_empty():
		return ""
	return DISPLAY_NAMES.get(item_id, item_id)


static func is_stackable(item_id: String) -> bool:
	return STACKABLE.has(item_id)
