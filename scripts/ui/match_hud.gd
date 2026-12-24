class_name MatchHud
extends CanvasLayer
## Team Deathmatch HUD: round scores (team kills in Timed Deathmatch) and the clock on a slip of
## paper at the top, countdowns and round results in the middle, money in the corner, and who you
## are watching while dead. Hidden in the sandbox.

const GO_MSEC := 1000

@onready var slip: PanelContainer = $Slip
@onready var red_score: Label = $Slip/Rows/TopBar/RedScore
@onready var clock: Label = $Slip/Rows/TopBar/Clock
@onready var blue_score: Label = $Slip/Rows/TopBar/BlueScore
@onready var round_label: Label = $Slip/Rows/RoundLabel
@onready var banner: Label = $Banner
@onready var sub_banner: Label = $SubBanner
@onready var spectating: Label = $Spectating

var match_director: MatchDirector
var state: Dictionary = {}
var round_phase := -1
var go_until_msec := 0
## Bottom left: the local player's money and, while it lasts, "B buy". Team Deathmatch only.
var money_label: Label


func _ready() -> void:
	slip.add_theme_stylebox_override("panel", FieldKit.create_hud_paper_style(FieldKit.PAPER_SLIP, 10.0, 4.0))
	red_score.add_theme_color_override("font_color", FieldKit.COLOR_RED_PEN)
	blue_score.add_theme_color_override("font_color", FieldKit.COLOR_BLUE_PEN)
	clock.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	round_label.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	for score: Label in [red_score, blue_score]:
		score.add_theme_font_override("font", FieldKit.FONT_TITLE)
	clock.add_theme_font_override("font", FieldKit.FONT_FIGURES)
	# Printed lines between the clock and the scores.
	var lines := StyleBoxFlat.new()
	lines.draw_center = false
	lines.border_color = FieldKit.COLOR_INK
	lines.border_width_left = 2
	lines.border_width_right = 2
	clock.add_theme_stylebox_override("normal", lines)

	money_label = Label.new()
	money_label.name = "Money"
	money_label.add_theme_font_override("font", FieldKit.FONT_FIGURES)
	money_label.add_theme_font_size_override("font_size", 20)
	money_label.add_theme_color_override("font_color", FieldKit.COLOR_INK)
	money_label.add_theme_stylebox_override("normal", FieldKit.create_hud_paper_style(FieldKit.PAPER_TAG, 14.0, 5.0))
	money_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	money_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	money_label.offset_left = 20.0
	money_label.offset_top = -20.0
	money_label.offset_bottom = -20.0
	money_label.visible = false
	add_child(money_label)


func bind_director(director: MatchDirector) -> void:
	match_director = director


func set_state(new_state: Dictionary) -> void:
	var new_phase := int(new_state.get("round_phase", -1))
	if new_phase == TeamDeathmatchMode.RoundPhase.LIVE and round_phase == TeamDeathmatchMode.RoundPhase.FREEZE:
		go_until_msec = Time.get_ticks_msec() + GO_MSEC
	round_phase = new_phase
	state = new_state
	visible = MatchSettings.is_team_mode(int(state.get("mode", MatchSettings.Mode.SANDBOX)))
	var scores: Array = state.get("scores", [0, 0])
	red_score.text = str(scores[0]) if scores.size() > 0 else "0"
	blue_score.text = str(scores[1]) if scores.size() > 1 else "0"
	round_label.text = get_match_info_text(state)
	refresh()


func set_spectating(player_name: String) -> void:
	if player_name.is_empty():
		spectating.text = ""
	else:
		spectating.text = "Spectating %s   (left / right click to switch)" % player_name


func _process(_delta: float) -> void:
	if visible:
		refresh()


func refresh() -> void:
	var seconds := match_director.get_phase_seconds_left() if match_director != null else -1.0
	refresh_money()
	clock.text = format_clock(seconds) if seconds >= 0.0 else "--:--"
	banner.remove_theme_color_override("font_color")
	sub_banner.text = ""
	match round_phase:
		TeamDeathmatchMode.RoundPhase.WARMUP:
			banner.text = "WARMUP"
			sub_banner.text = "Waiting for players on both teams"
		TeamDeathmatchMode.RoundPhase.FREEZE:
			banner.text = str(maxi(ceili(seconds), 1)) if seconds >= 0.0 else ""
			sub_banner.text = "Match starts" if is_timed(state) else "Round %d" % int(state.get("round", 1))
		TeamDeathmatchMode.RoundPhase.LIVE:
			banner.text = "GO" if Time.get_ticks_msec() < go_until_msec else ""
		TeamDeathmatchMode.RoundPhase.ROUND_END:
			var round_winner := int(state.get("round_winner", Team.Id.NONE))
			banner.text = get_round_result_text(round_winner)
			banner.add_theme_color_override("font_color", Team.get_color(round_winner) if Team.is_playable(round_winner) else Color.WHITE)
			if bool(state.get("half_time", false)):
				sub_banner.text = "HALF TIME: SWITCHING SIDES"
		TeamDeathmatchMode.RoundPhase.MATCH_END:
			var match_winner := int(state.get("match_winner", Team.Id.NONE))
			banner.text = get_match_result_text(match_winner)
			banner.add_theme_color_override("font_color", Team.get_color(match_winner) if Team.is_playable(match_winner) else Color.WHITE)
			sub_banner.text = "Waiting for the admin to start a new match"
		_:
			banner.text = ""


func refresh_money() -> void:
	if money_label == null:
		return
	var text := get_money_text()
	if money_label.text == text:
		return
	money_label.text = text
	money_label.visible = not text.is_empty()
	money_label.reset_size()


func get_money_text() -> String:
	if match_director == null or not multiplayer.has_multiplayer_peer():
		return ""
	var money := match_director.get_money_from_state(multiplayer.get_unique_id())
	if money < 0:
		return ""
	return "$%d  B buy" % money if match_director.get_buy_seconds_left() >= 0.0 else "$%d" % money


static func is_timed(match_state: Dictionary) -> bool:
	return int(match_state.get("mode", MatchSettings.Mode.SANDBOX)) == MatchSettings.Mode.TIMED_DEATHMATCH


## The line under the scores: the round count, or the Timed Deathmatch rule.
static func get_match_info_text(match_state: Dictionary) -> String:
	if is_timed(match_state):
		return "Most kills in %d min wins" % int(match_state.get("match_minutes", 0))
	return "Round %d / %d   ·   first to %d" % [
		maxi(int(match_state.get("round", 0)), 1),
		int(match_state.get("round_limit", 0)),
		int(match_state.get("rounds_to_win", 0)),
	]


static func format_clock(seconds: float) -> String:
	var total := maxi(ceili(seconds), 0)
	return "%d:%02d" % [floori(total / 60.0), total % 60]


static func get_round_result_text(winning_team: int) -> String:
	if Team.is_playable(winning_team):
		return "%s WINS THE ROUND" % Team.get_display_name(winning_team).to_upper()
	return "DRAW: NOBODY SCORES"


static func get_match_result_text(winning_team: int) -> String:
	if Team.is_playable(winning_team):
		return "%s WINS THE MATCH" % Team.get_display_name(winning_team).to_upper()
	return "THE MATCH IS A DRAW"
