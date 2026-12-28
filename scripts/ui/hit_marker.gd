class_name HitMarker
extends Control
## Four short strokes round the middle of the screen when the server confirms that the local
## player's bullet hurt somebody; red and longer when it killed.

const HIT_SECONDS := 0.25
const KILL_SECONDS := 0.5
const GAP := 6.0
const HIT_LENGTH := 7.0
const KILL_LENGTH := 11.0
const WIDTH := 2.0
const COLOR_HIT := FieldKit.COLOR_LIGHT_TEXT
const COLOR_KILL := Color("d4482f")

var is_kill: bool = false
var seconds_left: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false


func _process(delta: float) -> void:
	if not visible:
		return
	seconds_left -= delta
	visible = seconds_left > 0.0
	modulate.a = clampf(seconds_left / HIT_SECONDS, 0.0, 1.0)


## A hit right after a kill doesn't hide the kill.
func show_hit(killed: bool) -> void:
	is_kill = killed or (visible and is_kill)
	seconds_left = KILL_SECONDS if is_kill else HIT_SECONDS
	modulate.a = 1.0
	visible = true
	queue_redraw()


func _draw() -> void:
	var length := KILL_LENGTH if is_kill else HIT_LENGTH
	for corner: Vector2 in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
		var outward := corner.normalized()
		var from := size * 0.5 + outward * GAP
		var to := from + outward * length
		draw_line(from, to, FieldKit.COLOR_HUD_EDGE, WIDTH + 2.0, true)
		draw_line(from, to, COLOR_KILL if is_kill else COLOR_HIT, WIDTH, true)
