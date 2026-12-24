class_name MapCatalog
extends RefCounted
## The maps a match can be played on. A map is a scene loaded under World/Map. It brings its own
## ground, light and WorldEnvironment, player spawn markers (Marker3Ds in the "player_spawn"
## group), team SpawnZones and an optional LootCrates node.

const DEFAULT := "zakopy"
## In the order the admin's match settings list them.
const MAPS: Array[Dictionary] = [
	{"id": "zakopy", "name": "Zákopy", "scene": "res://scenes/maps/zakopy.tscn"},
	{"id": "mapa2", "name": "mapa2", "scene": "res://scenes/maps/mapa2.tscn"},
	{"id": "tunnel", "name": "Tunnel", "scene": "res://scenes/maps/tunnel.tscn"},
	{"id": "kotlina", "name": "Kotlina", "scene": "res://scenes/maps/kotlina.tscn"},
]


static func has_map(map_id: String) -> bool:
	return not get_entry(map_id).is_empty()


static func get_entry(map_id: String) -> Dictionary:
	for entry in MAPS:
		if entry.id == map_id:
			return entry
	return {}


## The map's name on screen, or the id for an unknown map.
static func get_display_name(map_id: String) -> String:
	return str(get_entry(map_id).get("name", map_id))


## The map's scene path, or "" for an unknown map.
static func get_scene_path(map_id: String) -> String:
	return str(get_entry(map_id).get("scene", ""))


## A known map id: map_id itself, or DEFAULT when it is unknown.
static func sanitize(map_id: String) -> String:
	return map_id if has_map(map_id) else DEFAULT
