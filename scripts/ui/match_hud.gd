class_name MatchHud
extends CanvasLayer
## Team Deathmatch HUD: round scores (team kills in Timed Deathmatch) and the clock at the top,
## countdowns and round results in the middle, and who you are watching while dead. Hidden in
## the sandbox.

const GO_MSEC := 1000

@onready var red_score: Label = $TopBar/RedScore
@onready var clock: Label = $TopBar/Clock
@onready var blue_score: Label = $TopBar/BlueScore
@onready var round_label: Label = $RoundLabel
@onready var banner: Label = $Banner
@onready var sub_banner: Label = $SubBanner
@onready var spectating: Label = $Spectating

var match_director: MatchDirector
var state: Dictionary = {}
var round_phase := -1
var go_until_msec := 0
## Bottom left: the local player's money and, while it lasts, "B  buy". Team Deathmatch only.
var money_label: Label


func _ready() -> void:
	money_label = Label.new()
	money_label.name = "Money"
	money_label.add_theme_font_size_override("font_size", 22)
	money_label.add_theme_color_override("font_color", BuyMenu.COLOR_MONEY)
	money_label.add_theme_color_override("font_outline_color", Color.BLACK)
	money_label.add_theme_constant_override("outline_size", 4)
	money_label.anchor_top = 1.0
	money_label.anchor_bottom = 1.0
	money_label.offset_left = 24.0
	money_label.offset_top = -150.0
	money_label.offset_bottom = -120.0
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
	if match_director == null or not multiplayer.has_multiplayer_peer():
		money_label.text = ""
		return
	var money := match_director.get_money_from_state(multiplayer.get_unique_id())
	if money < 0:
		money_label.text = ""
	elif match_director.get_buy_seconds_left() >= 0.0:
		money_label.text = "$%d    B  buy" % money
	else:
		money_label.text = "$%d" % money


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
