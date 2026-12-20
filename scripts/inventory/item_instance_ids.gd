class_name ItemInstanceIds
extends RefCounted
## Server-side source of item instance ids: one counter for every item in the game, so an id
## names one specific item and is never reused while the server runs.

static var next_id: int = 1


static func allocate() -> int:
	var instance_id := next_id
	next_id += 1
	return instance_id
