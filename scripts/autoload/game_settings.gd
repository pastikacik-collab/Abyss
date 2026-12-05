extends Node
## Local preferences only; never use these values as trusted match data.

const SETTINGS_PATH := "user://settings.cfg"

var config := ConfigFile.new()


func _ready() -> void:
	config.load(SETTINGS_PATH)


func get_setting(section: String, key: String, default_value: Variant = null) -> Variant:
	return config.get_value(section, key, default_value)


func set_setting(section: String, key: String, value: Variant) -> Error:
	config.set_value(section, key, value)
	return config.save(SETTINGS_PATH)
