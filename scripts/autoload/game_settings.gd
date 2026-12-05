extends Node
## Local preferences only; never use these values as trusted match data.

const SETTINGS_PATH := "user://settings.cfg"

var _config := ConfigFile.new()


func _ready() -> void:
	_config.load(SETTINGS_PATH)


func get_setting(section: String, key: String, default_value: Variant = null) -> Variant:
	return _config.get_value(section, key, default_value)


func set_setting(section: String, key: String, value: Variant) -> Error:
	_config.set_value(section, key, value)
	return _config.save(SETTINGS_PATH)
