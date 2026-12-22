extends Node
## Local preferences only; never use these values as trusted match data.

const SETTINGS_PATH := "user://settings.cfg"
const DEFAULT_MASTER_VOLUME := 50.0
const MIN_MOUSE_SENSITIVITY := 0.1
const MAX_MOUSE_SENSITIVITY := 3.0

var config := ConfigFile.new()


func _ready() -> void:
	config.load(SETTINGS_PATH)


func get_setting(section: String, key: String, default_value: Variant = null) -> Variant:
	return config.get_value(section, key, default_value)


func set_setting(section: String, key: String, value: Variant) -> Error:
	config.set_value(section, key, value)
	return config.save(SETTINGS_PATH)


# --- Settings the menus edit ----------------------------------------------------------------------

func get_master_volume() -> float:
	return clampf(float(get_setting("audio", "master_volume", DEFAULT_MASTER_VOLUME)), 0.0, 100.0)


## Percent. Applied at once and kept.
func set_master_volume(percent: float) -> void:
	set_setting("audio", "master_volume", clampf(percent, 0.0, 100.0))
	apply_master_volume()


func apply_master_volume() -> void:
	var master_bus := AudioServer.get_bus_index("Master")
	if master_bus >= 0:
		AudioServer.set_bus_volume_linear(master_bus, get_master_volume() / 100.0)


## Multiplies the normal mouse speed.
func get_mouse_sensitivity() -> float:
	return clampf(float(get_setting("input", "mouse_sensitivity", 1.0)), MIN_MOUSE_SENSITIVITY, MAX_MOUSE_SENSITIVITY)


func set_mouse_sensitivity(multiplier: float) -> void:
	set_setting("input", "mouse_sensitivity", clampf(multiplier, MIN_MOUSE_SENSITIVITY, MAX_MOUSE_SENSITIVITY))


func is_fullscreen() -> bool:
	return bool(get_setting("video", "fullscreen", false))


func set_fullscreen(enabled: bool) -> void:
	set_setting("video", "fullscreen", enabled)
	apply_window_mode()


## Called when the start screen opens, so clients joining from launch arguments stay in a window.
func apply_window_mode() -> void:
	# The editor's embedded game view has no window of its own to resize.
	if DisplayServer.get_name() == "headless" or Engine.is_embedded_in_editor():
		return
	var window := get_window()
	if is_fullscreen():
		window.mode = Window.MODE_FULLSCREEN
	elif window.mode == Window.MODE_FULLSCREEN:
		window.mode = Window.MODE_WINDOWED
