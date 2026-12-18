class_name Sounds
extends RefCounted
## Plays the sound nodes that scenes carry (AudioStreamPlayer3D children such as "EquipAudio").
## Keeping sounds as nodes in the scenes means their file, volume and range are edited in the
## editor, and a scene without a given node simply stays silent.


## Plays `owner`'s child `child_name` if it is a sound with a stream. Silent on a headless server.
## `volume_offset_db` is added to the node's own volume for this play only.
static func play_child(owner: Node, child_name: StringName, volume_offset_db: float = 0.0) -> bool:
	if owner == null:
		return false
	return play(owner.get_node_or_null(NodePath(String(child_name))) as AudioStreamPlayer3D, volume_offset_db)


## Plays `player` if it has a stream. Silent on a headless server.
static func play(player: AudioStreamPlayer3D, volume_offset_db: float = 0.0) -> bool:
	if player == null or player.stream == null or not player.is_inside_tree():
		return false
	if DisplayServer.get_name() == "headless":
		return false
	if not player.has_meta("base_volume_db"):
		player.set_meta("base_volume_db", player.volume_db)
	player.volume_db = float(player.get_meta("base_volume_db")) + volume_offset_db
	player.play()
	return true


## Seconds the longest sound under `root` lasts (0 when it has none).
static func get_longest_length(root: Node) -> float:
	var longest := 0.0
	for node in root.find_children("*", "AudioStreamPlayer3D", true, false):
		var player := node as AudioStreamPlayer3D
		if player.stream != null:
			longest = maxf(longest, player.stream.get_length() / maxf(player.pitch_scale, 0.01))
	return longest
