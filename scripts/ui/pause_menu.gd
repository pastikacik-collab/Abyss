extends CanvasLayer
## In-game menu controls and master volume.

signal continue_requested
signal disconnect_requested
signal respawn_all_requested
signal respawn_self_requested
signal randomize_spawns_requested

@onready var volume_slider: HSlider = $Center/Panel/Margin/Content/VolumeSlider
@onready var volume_label: Label = $Center/Panel/Margin/Content/VolumeLabel


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	volume_slider.value = 2.0
	volume_slider.value_changed.connect(_on_volume_changed)
	$Center/Panel/Margin/Content/ContinueButton.pressed.connect(_on_continue_pressed)
	$Center/Panel/Margin/Content/DisconnectButton.pressed.connect(_on_disconnect_pressed)
	$Center/Panel/Margin/Content/QuitButton.pressed.connect(_on_quit_pressed)
	$Center/Panel/Margin/Content/RespawnAllButton.pressed.connect(func(): respawn_all_requested.emit())
	$Center/Panel/Margin/Content/RespawnSelfButton.pressed.connect(func(): respawn_self_requested.emit())
	$Center/Panel/Margin/Content/RandomSpawnsButton.pressed.connect(func(): randomize_spawns_requested.emit())
	set_match_controls_visible(false)
	_on_volume_changed(volume_slider.value)


func set_match_controls_visible(visible_p: bool) -> void:
	$Center/Panel/Margin/Content/MatchControlsLabel.visible = visible_p
	$Center/Panel/Margin/Content/RandomSpawnsButton.visible = visible_p


func set_self_respawn_visible(visible_p: bool) -> void:
	$Center/Panel/Margin/Content/RespawnSelfButton.visible = visible_p


func _on_volume_changed(value: float) -> void:
	volume_label.text = "Master volume: %d%%" % roundi(value)
	_apply_master_volume(value)


func _on_continue_pressed() -> void:
	continue_requested.emit()


func _on_disconnect_pressed() -> void:
	disconnect_requested.emit()


func _on_quit_pressed() -> void:
	NetworkSession.close_session()
	get_tree().quit()


func _apply_master_volume(percent: float) -> void:
	var master_bus := AudioServer.get_bus_index("Master")
	if master_bus >= 0:
		AudioServer.set_bus_volume_linear(master_bus, percent / 100.0)
