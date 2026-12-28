class_name TeamDeathmatchMode
extends GameMode
## Red against Blue in rounds, like CS without the bomb. Each round starts with a freeze time in
## the teams' spawn zones; a team wins the round by wiping out the other, or by having more
## players alive when the timer runs out. The first team to rounds_to_win wins the match.
## At half time the teams swap spawn zones. See docs/plans/team_deathmatch.md.
##
## Economy: players start every round with what they survived the last one with, and buy more
## with money during the freeze time (and a little after). Money comes from round results and
## kills and carries over between rounds; at the first round and at half time everyone goes back
## to START_MONEY with empty pockets. Everyone without a ROUND_PISTOL_ID gets one free at the start
## of every round; it is not for sale.

enum RoundPhase { WARMUP, FREEZE, LIVE, ROUND_END, MATCH_END }

const HALF_TIME_EXTRA_SECONDS := 5
const TEAMS: Array[int] = [Team.Id.RED, Team.Id.BLUE]

const START_MONEY := 800
const MAX_MONEY := 8000
const ROUND_WIN_MONEY := 2600
## Loss bonus: each player on a team that lost (or drew) gets ROUND_LOSS_MONEY for its first
## round lost in a row, LOSS_BONUS_STEP more for every further one, up to MAX_LOSS_MONEY. A round
## win resets the team's streak.
const ROUND_LOSS_MONEY := 1600
const LOSS_BONUS_STEP := 200
const MAX_LOSS_MONEY := 2200
## What killing an enemy pays, by what killed them (see get_kill_money_key). A big gun pays
## least; so does anything else (a rocket, or a death whose cause isn't known).
const PISTOL_KILL_MONEY := 500
const SMG_KILL_MONEY := 600
const RIFLE_KILL_MONEY := 300
const GRENADE_KILL_MONEY := 1000
const KNIFE_KILL_MONEY := 1000
## Source ids (see CombatService.LAST_HIT_META) by their first word: "pistol_makarov" is a pistol.
const SOURCE_PISTOL := "pistol"
const SOURCE_SMG := "smg"
const SOURCE_GRENADE := "grenade"
const SOURCE_KNIFE := "knife"
## Taken for killing a teammate.
const TEAM_KILL_MONEY := 1000
## Handed out free at the start of every round to each player who doesn't carry one.
const ROUND_PISTOL_ID := "pistol_makarov"
## The buy screen stays usable this long into the live round.
const BUY_SECONDS_AFTER_FREEZE := 15

## The money rules the admin can tune during a game (see MatchDirector.set_money_setting). The
## constants above are their defaults.
const MONEY_START := &"start"
const MONEY_MAX := &"max"
const MONEY_ROUND_WIN := &"round_win"
const MONEY_ROUND_LOSS := &"round_loss"
const MONEY_LOSS_STEP := &"loss_step"
const MONEY_LOSS_MAX := &"loss_max"
const MONEY_KILL_PISTOL := &"kill_pistol"
const MONEY_KILL_SMG := &"kill_smg"
const MONEY_KILL_RIFLE := &"kill_rifle"
const MONEY_KILL_GRENADE := &"kill_grenade"
const MONEY_KILL_KNIFE := &"kill_knife"
const MONEY_TEAM_KILL := &"team_kill"
const MONEY_SETTINGS: Array[Dictionary] = [
	{"key": MONEY_START, "label": "Starting money", "hint": "at the first round and half time", "default": START_MONEY},
	{"key": MONEY_MAX, "label": "Money cap", "hint": "most a player can hold", "default": MAX_MONEY},
	{"key": MONEY_ROUND_WIN, "label": "Round win", "hint": "each player on the winning team", "default": ROUND_WIN_MONEY},
	{"key": MONEY_ROUND_LOSS, "label": "Round loss or draw", "hint": "first one in a row, each player", "default": ROUND_LOSS_MONEY},
	{"key": MONEY_LOSS_STEP, "label": "Loss bonus step", "hint": "added per further loss in a row", "default": LOSS_BONUS_STEP},
	{"key": MONEY_LOSS_MAX, "label": "Loss bonus cap", "hint": "most a lost round pays", "default": MAX_LOSS_MONEY},
	{"key": MONEY_KILL_PISTOL, "label": "Pistol kill", "hint": "for killing an enemy with a pistol", "default": PISTOL_KILL_MONEY},
	{"key": MONEY_KILL_SMG, "label": "SMG kill", "hint": "for killing an enemy with an SMG", "default": SMG_KILL_MONEY},
	{"key": MONEY_KILL_RIFLE, "label": "Rifle kill", "hint": "with a rifle or anything else", "default": RIFLE_KILL_MONEY},
	{"key": MONEY_KILL_GRENADE, "label": "Grenade kill", "hint": "for killing an enemy with a grenade", "default": GRENADE_KILL_MONEY},
	{"key": MONEY_KILL_KNIFE, "label": "Knife kill", "hint": "for killing an enemy with a knife", "default": KNIFE_KILL_MONEY},
	{"key": MONEY_TEAM_KILL, "label": "Team kill fine", "hint": "taken for killing a teammate", "default": TEAM_KILL_MONEY},
]

## peer_id -> Team.Id (NONE = spectating) for every player in the match, alive or dead.
var roster: Dictionary[int, int] = {}
## Team moves made during a round. They apply when the next round starts.
var pending_teams: Dictionary[int, int] = {}
var round_phase: RoundPhase = RoundPhase.WARMUP
## The round being played, from 1. 0 before the first round.
var round_number := 0
var team_scores: Dictionary[int, int] = {Team.Id.RED: 0, Team.Id.BLUE: 0}
## True while the teams play from each other's spawn zones (second half).
var sides_swapped := false
## The round that just ended was the last one of the first half; sides swap at the next round.
var half_time := false
var match_decided := false
var round_winner: int = Team.Id.NONE
var match_winner: int = Team.Id.NONE
## When the current phase ends, in Time.get_ticks_msec(). 0 when it has no end (warmup, match end).
var phase_ends_msec := 0
var round_end_check_queued := false
## peer_id -> money. Kept between rounds; reset at the first round and at half time.
var money: Dictionary[int, int] = {}
## Team.Id -> rounds lost (or drawn) in a row, for the loss bonus. Reset along with the money.
var loss_streaks: Dictionary[int, int] = {Team.Id.RED: 0, Team.Id.BLUE: 0}
## When the live part of the round began, in Time.get_ticks_msec().
var live_started_msec := 0


func get_mode_id() -> MatchSettings.Mode:
	return MatchSettings.Mode.TEAM_DEATHMATCH


func has_fixed_teams() -> bool:
	return true


func allows_playtest_controls() -> bool:
	return false


func allows_bots() -> bool:
	return false


# --- Teams --------------------------------------------------------------------------------------

func assign_team(peer_id: int, _slot: int) -> int:
	if not roster.has(peer_id):
		roster[peer_id] = get_smaller_team()
	if not money.has(peer_id):
		money[peer_id] = get_start_money()
	return roster[peer_id]


func get_team_for_player(peer_id: int) -> int:
	return int(roster.get(peer_id, Team.Id.NONE))


func get_player_color(_peer_id: int, team_id: int) -> Color:
	return Team.get_color(team_id)


func on_player_registered(peer_id: int, team_id: int) -> void:
	if Team.is_playable(team_id):
		roster[peer_id] = team_id


func get_next_teams() -> Dictionary:
	var next_teams: Dictionary = roster.duplicate()
	next_teams.merge(pending_teams, true)
	return next_teams


func are_teammates(first_peer_id: int, second_peer_id: int) -> bool:
	var first_team := get_team_for_player(first_peer_id)
	return Team.is_playable(first_team) and first_team == get_team_for_player(second_peer_id)


func get_team_members(team_id: int) -> Array[int]:
	var members: Array[int] = []
	for peer_id in roster:
		if roster[peer_id] == team_id:
			members.append(peer_id)
	return members


func get_team_member_count(team_id: int) -> int:
	return get_team_members(team_id).size()


## Red on a tie, so the first player to join is Red.
func get_smaller_team() -> int:
	if get_team_member_count(Team.Id.BLUE) < get_team_member_count(Team.Id.RED):
		return Team.Id.BLUE
	return Team.Id.RED


func is_round_running() -> bool:
	return round_phase == RoundPhase.FREEZE or round_phase == RoundPhase.LIVE or round_phase == RoundPhase.ROUND_END


## During a round the move waits for the next round; otherwise it applies now.
func set_player_team(peer_id: int, team_id: int) -> bool:
	if not place_player(peer_id, team_id):
		return false
	after_team_changes()
	return true


## Splits the players (not the spectators) into two random, even teams.
func shuffle_teams() -> bool:
	var next_teams := get_next_teams()
	var players: Array[int] = []
	for peer_id in next_teams:
		if Team.is_playable(int(next_teams[peer_id])):
			players.append(peer_id)
	players.shuffle()
	for index in range(players.size()):
		place_player(players[index], TEAMS[index % 2])
	after_team_changes()
	return true


func place_player(peer_id: int, team_id: int) -> bool:
	if not roster.has(peer_id) or not (Team.is_playable(team_id) or team_id == Team.Id.NONE):
		return false
	if is_round_running():
		if roster[peer_id] == team_id:
			pending_teams.erase(peer_id)
		else:
			pending_teams[peer_id] = team_id
	else:
		roster[peer_id] = team_id
	return true


func after_team_changes() -> void:
	if round_phase == RoundPhase.WARMUP:
		for peer_id in roster:
			var body_team := get_body_team(peer_id)
			if body_team != roster[peer_id]:
				spawn_or_remove_for_warmup(peer_id)
		if start_round_if_ready():
			return
	broadcast()


## The team of the peer's current body, or NONE when they have no body.
func get_body_team(peer_id: int) -> int:
	var registry := get_registry()
	var player: CharacterBody3D = registry.get_player(peer_id) if registry != null else null
	return int(player.get("team_id")) if player != null else Team.Id.NONE


func apply_pending_teams() -> void:
	for peer_id in pending_teams:
		if roster.has(peer_id):
			roster[peer_id] = pending_teams[peer_id]
	pending_teams.clear()


## Moves the latest players from the bigger team until the teams differ by at most one.
func rebalance_teams() -> Array[int]:
	var moved: Array[int] = []
	while true:
		var red := get_team_members(Team.Id.RED)
		var blue := get_team_members(Team.Id.BLUE)
		if absi(red.size() - blue.size()) < 2:
			break
		var from_team := red if red.size() > blue.size() else blue
		var peer_id: int = from_team.back()
		roster[peer_id] = Team.get_opponent(roster[peer_id])
		moved.append(peer_id)
	return moved


# --- Match and rounds ---------------------------------------------------------------------------

func on_match_started(peer_ids: Array[int]) -> void:
	round_number = 0
	team_scores = {Team.Id.RED: 0, Team.Id.BLUE: 0}
	sides_swapped = false
	half_time = false
	match_decided = false
	round_winner = Team.Id.NONE
	match_winner = Team.Id.NONE
	apply_pending_teams()
	for peer_id in roster.keys():
		if not peer_ids.has(peer_id):
			roster.erase(peer_id)
	for peer_id in peer_ids:
		assign_team(peer_id, 0)
	if not start_round_if_ready():
		enter_warmup()


## Waiting for both teams to have a player. Everyone on a team can walk around.
func enter_warmup() -> void:
	round_phase = RoundPhase.WARMUP
	phase_ends_msec = 0
	director.player_teams.clear()
	for peer_id in roster:
		spawn_or_remove_for_warmup(peer_id)
	broadcast()


func spawn_or_remove_for_warmup(peer_id: int) -> void:
	var team_id := get_team_for_player(peer_id)
	if Team.is_playable(team_id):
		spawn_player_in_zone(peer_id, team_id, get_spawn_positions(team_id, 1)[0], false)
	else:
		remove_body(peer_id)


func both_teams_have_players() -> bool:
	return get_team_member_count(Team.Id.RED) > 0 and get_team_member_count(Team.Id.BLUE) > 0


func start_round_if_ready() -> bool:
	apply_pending_teams()
	if get_settings().auto_balance:
		rebalance_teams()
	if not both_teams_have_players():
		return false
	start_round()
	return true


func start_round() -> void:
	var fresh_start := round_number == 0 or half_time
	if half_time:
		sides_swapped = not sides_swapped
		half_time = false
	round_number += 1
	round_winner = Team.Id.NONE
	clear_round_leftovers()
	director.player_teams.clear()
	# Set before the spawns: bodies spawned in a round get no free items.
	round_phase = RoundPhase.FREEZE
	if fresh_start:
		reset_money()
	for peer_id in roster:
		if not Team.is_playable(roster[peer_id]):
			remove_body(peer_id)
	for team_id in TEAMS:
		var members := get_team_members(team_id)
		var positions := get_spawn_positions(team_id, members.size())
		for index in range(members.size()):
			spawn_player_in_zone(members[index], team_id, positions[index], true)
			if fresh_start:
				clear_carried(members[index])
			give_round_pistol(members[index])
	if get_settings().freeze_seconds <= 0:
		begin_live()
		return
	phase_ends_msec = Time.get_ticks_msec() + get_settings().freeze_seconds * 1000
	broadcast()


func begin_live() -> void:
	round_phase = RoundPhase.LIVE
	live_started_msec = Time.get_ticks_msec()
	phase_ends_msec = Time.get_ticks_msec() + get_settings().round_seconds * 1000
	var registry := get_registry()
	if registry != null:
		for player in registry.get_players():
			(player.get_node("State") as PlayerState).actions_locked = false
	broadcast()
	queue_round_end_check()


func end_round(winning_team: int) -> void:
	round_phase = RoundPhase.ROUND_END
	round_winner = winning_team
	if Team.is_playable(winning_team):
		team_scores[winning_team] += 1
	pay_round_rewards(winning_team)
	var settings := get_settings()
	var red_score := team_scores[Team.Id.RED]
	var blue_score := team_scores[Team.Id.BLUE]
	match_decided = (
		red_score >= settings.rounds_to_win
		or blue_score >= settings.rounds_to_win
		or round_number >= settings.round_limit
	)
	if match_decided:
		match_winner = Team.Id.NONE
		if red_score > blue_score:
			match_winner = Team.Id.RED
		elif blue_score > red_score:
			match_winner = Team.Id.BLUE
	half_time = (
		not match_decided
		and settings.swap_sides_at_half
		and settings.round_limit > 1
		and round_number == floori(settings.round_limit / 2.0)
	)
	var delay := settings.round_end_seconds + (HALF_TIME_EXTRA_SECONDS if half_time else 0)
	phase_ends_msec = Time.get_ticks_msec() + delay * 1000
	broadcast()


func end_match() -> void:
	round_phase = RoundPhase.MATCH_END
	phase_ends_msec = 0
	director.finish_match(match_winner, "rounds")
	broadcast()


func tick(now_msec: int) -> void:
	if phase_ends_msec <= 0 or now_msec < phase_ends_msec:
		return
	match round_phase:
		RoundPhase.FREEZE:
			begin_live()
		RoundPhase.LIVE:
			end_round(get_time_out_winner())
		RoundPhase.ROUND_END:
			if match_decided:
				end_match()
			elif not start_round_if_ready():
				enter_warmup()


## When the timer runs out: the team with more players alive, or a draw.
func get_time_out_winner() -> int:
	var red_alive := count_alive(Team.Id.RED)
	var blue_alive := count_alive(Team.Id.BLUE)
	if red_alive > blue_alive:
		return Team.Id.RED
	if blue_alive > red_alive:
		return Team.Id.BLUE
	return Team.Id.NONE


func count_alive(team_id: int) -> int:
	var count := 0
	for peer_id in director.player_teams:
		if director.player_teams[peer_id] == team_id:
			count += 1
	return count


## Checks at the end of the frame, so players killed by the same blast die "at the same time".
func queue_round_end_check() -> void:
	if round_end_check_queued:
		return
	round_end_check_queued = true
	check_round_end.call_deferred()


func check_round_end() -> void:
	round_end_check_queued = false
	if round_phase != RoundPhase.FREEZE and round_phase != RoundPhase.LIVE:
		return
	var red_alive := count_alive(Team.Id.RED)
	var blue_alive := count_alive(Team.Id.BLUE)
	if red_alive > 0 and blue_alive > 0:
		return
	if red_alive == 0 and blue_alive == 0:
		end_round(Team.Id.NONE)
	elif red_alive == 0:
		end_round(Team.Id.BLUE)
	else:
		end_round(Team.Id.RED)


# --- Player events ------------------------------------------------------------------------------

## Late joiners go on the smaller team. They play now in warmup or freeze time, otherwise they
## spectate until the next round.
func on_player_joined(peer_id: int) -> bool:
	var team_id := assign_team(peer_id, 0)
	match round_phase:
		RoundPhase.WARMUP:
			spawn_or_remove_for_warmup(peer_id)
			if not start_round_if_ready():
				broadcast()
		RoundPhase.FREEZE:
			spawn_player_in_zone(peer_id, team_id, get_spawn_positions(team_id, 1)[0], true)
			broadcast()
		_:
			broadcast()
	return false


func on_player_eliminated(_peer_id: int, _team_id: int) -> void:
	queue_round_end_check()


func on_player_left(peer_id: int, _team_id: int, _was_in_play: bool) -> void:
	roster.erase(peer_id)
	pending_teams.erase(peer_id)
	money.erase(peer_id)
	queue_round_end_check()
	broadcast()


# --- Damage and kills ---------------------------------------------------------------------------

func can_damage(attacker_peer_id: int, victim_peer_id: int) -> bool:
	if attacker_peer_id <= 0 or attacker_peer_id == victim_peer_id or get_settings().friendly_fire:
		return true
	return not are_teammates(attacker_peer_id, victim_peer_id)


func get_kill_credit(killer_peer_id: int, victim_peer_id: int) -> int:
	if not are_teammates(killer_peer_id, victim_peer_id):
		return 1
	return -1 if get_settings().team_kill_penalty else 0


func on_kill(killer_peer_id: int, victim_peer_id: int, credit: int, source: String = "") -> void:
	if not uses_economy() or not is_round_running():
		return
	if credit > 0:
		add_money(killer_peer_id, get_money_rule(get_kill_money_key(source)))
	elif are_teammates(killer_peer_id, victim_peer_id):
		add_money(killer_peer_id, -get_money_rule(MONEY_TEAM_KILL))
	broadcast()


## The money rule a kill pays by, from what made it: a pistol, an SMG, a knife or a grenade by
## name, and the rifle rule for a rifle and anything else.
static func get_kill_money_key(source: String) -> StringName:
	match source.get_slice("_", 0):
		SOURCE_PISTOL:
			return MONEY_KILL_PISTOL
		SOURCE_SMG:
			return MONEY_KILL_SMG
		SOURCE_KNIFE:
			return MONEY_KILL_KNIFE
		SOURCE_GRENADE:
			return MONEY_KILL_GRENADE
	return MONEY_KILL_RIFLE


# --- Money and buying ---------------------------------------------------------------------------

## Rounds with a shop. Timed Deathmatch has none: everyone respawns with the free loadout.
func uses_economy() -> bool:
	return true


## Free items only while warming up; in rounds players buy them.
func gives_starting_loadout() -> bool:
	return not uses_economy() or round_phase == RoundPhase.WARMUP


## A money rule's amount now: the admin's value, else the default.
func get_money_rule(key: StringName) -> int:
	return director.get_money_setting(key)


## What players get at a reset, never above the cap.
func get_start_money() -> int:
	return mini(get_money_rule(MONEY_START), get_money_rule(MONEY_MAX))


func get_money(peer_id: int) -> int:
	return int(money.get(peer_id, get_start_money()))


func add_money(peer_id: int, amount: int) -> void:
	money[peer_id] = clampi(get_money(peer_id) + amount, 0, get_money_rule(MONEY_MAX))


func reset_money() -> void:
	money.clear()
	for peer_id in roster:
		money[peer_id] = get_start_money()
	for team_id in TEAMS:
		loss_streaks[team_id] = 0


## What a lost (or drawn) round pays each player when it is the streak-th one in a row.
func get_loss_money(streak: int) -> int:
	var first := get_money_rule(MONEY_ROUND_LOSS)
	var amount := first + get_money_rule(MONEY_LOSS_STEP) * maxi(streak - 1, 0)
	return mini(amount, maxi(get_money_rule(MONEY_LOSS_MAX), first))


## A draw counts as a loss for both teams.
func pay_round_rewards(winning_team: int) -> void:
	if not uses_economy():
		return
	for team_id in TEAMS:
		loss_streaks[team_id] = 0 if team_id == winning_team else loss_streaks[team_id] + 1
	for peer_id in roster:
		var team_id := roster[peer_id]
		if not Team.is_playable(team_id):
			continue
		add_money(peer_id, get_money_rule(MONEY_ROUND_WIN) if team_id == winning_team else get_loss_money(loss_streaks[team_id]))


## Seconds left to buy this round, or -1 when the shop is shut.
func get_buy_seconds_left(now_msec: int = -1) -> float:
	if not uses_economy():
		return -1.0
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	match round_phase:
		RoundPhase.FREEZE:
			var freeze_left := maxf(float(phase_ends_msec - now_msec) / 1000.0, 0.0)
			return freeze_left + BUY_SECONDS_AFTER_FREEZE
		RoundPhase.LIVE:
			var left := float(live_started_msec + BUY_SECONDS_AFTER_FREEZE * 1000 - now_msec) / 1000.0
			return left if left > 0.0 else -1.0
	return -1.0


func handle_buy(peer_id: int, item_id: String) -> String:
	if not uses_economy():
		return super.handle_buy(peer_id, item_id)
	if get_buy_seconds_left() < 0.0:
		return "Buy time is over"
	var item := ItemRegistry.get_item(item_id)
	if item == null or item.price <= 0:
		return "Not for sale"
	var price := director.get_item_price(item_id)
	var registry := get_registry()
	var player: CharacterBody3D = registry.get_player(peer_id) if registry != null else null
	if player == null or not director.player_teams.has(peer_id):
		return "You are not in play"
	if get_money(peer_id) < price:
		return "Not enough money"
	var equipment := player.get_node("Equipment") as EquipmentController
	if item.buy_limit > 0 and equipment.count_towards_limit(item.id) + item.buy_amount > item.buy_limit:
		return "You can't carry more"
	if not equipment.give_bought(item, item.buy_amount, true):
		return "No room"
	add_money(peer_id, -price)
	broadcast()
	return ""


## Server: gives the player the round pistol (a full magazine, no spare ammo) unless they carry one.
func give_round_pistol(peer_id: int) -> void:
	var item := ItemRegistry.get_item(ROUND_PISTOL_ID)
	var registry := get_registry()
	var player: CharacterBody3D = registry.get_player(peer_id) if registry != null else null
	if item == null or player == null:
		return
	var equipment := player.get_node("Equipment") as EquipmentController
	if equipment.count_carried(ROUND_PISTOL_ID) == 0:
		equipment.give_bought(item, 1)


func clear_carried(peer_id: int) -> void:
	var registry := get_registry()
	var player: CharacterBody3D = registry.get_player(peer_id) if registry != null else null
	if player != null:
		(player.get_node("Equipment") as EquipmentController).clear_carried()


# --- World --------------------------------------------------------------------------------------

func get_registry() -> PlayerRegistry:
	return director.get_node_or_null("../World/Players") as PlayerRegistry


## The zone a team spawns in this half. Null when the map has none.
func get_spawn_zone(team_id: int) -> SpawnZone:
	for node in director.get_tree().get_nodes_in_group(SpawnZone.GROUP):
		var zone := node as SpawnZone
		if zone != null and get_zone_team(zone) == team_id:
			return zone
	return null


## The team spawning in a zone right now, after any half-time swap.
func get_zone_team(zone: SpawnZone) -> int:
	return Team.get_opponent(zone.team) if sides_swapped else int(zone.team)


func get_spawn_positions(team_id: int, count: int) -> Array[Vector3]:
	var zone := get_spawn_zone(team_id)
	if zone != null:
		return zone.get_spawn_positions(count)
	var registry := get_registry()
	if registry != null:
		return registry.get_distinct_spawn_positions(count)
	var positions: Array[Vector3] = []
	positions.resize(count)
	positions.fill(Vector3.ZERO)
	return positions


func spawn_player_in_zone(peer_id: int, team_id: int, spawn_position: Vector3, locked: bool) -> void:
	var registry := get_registry()
	if registry == null:
		return
	var player := registry.respawn_peer_at(peer_id, spawn_position)
	if player == null:
		return
	(player.get_node("State") as PlayerState).actions_locked = locked
	director.register_player(peer_id, team_id)


func remove_body(peer_id: int) -> void:
	director.player_teams.erase(peer_id)
	var registry := get_registry()
	if registry != null:
		registry.remove_player(peer_id)


## Refills the random loot crates and clears grenades still flying or rolling from the last round. Smoke is cleared on each peer when the
## freeze time starts (see GameRoot).
func clear_round_leftovers() -> void:
	RandomLoot.refill_crates(director.get_tree())
	var grenades := director.get_node_or_null("../World/Grenades")
	if grenades == null:
		return
	for child in grenades.get_children():
		if child is Grenade:
			child.queue_free()


# --- State for clients --------------------------------------------------------------------------

func get_match_state() -> Dictionary:
	var settings := get_settings()
	var seconds_left := -1.0
	if phase_ends_msec > 0:
		seconds_left = maxf(float(phase_ends_msec - Time.get_ticks_msec()) / 1000.0, 0.0)
	return {
		"mode": int(get_mode_id()),
		"round_phase": int(round_phase),
		"round": round_number,
		"round_limit": settings.round_limit,
		"rounds_to_win": settings.rounds_to_win,
		"scores": [team_scores[Team.Id.RED], team_scores[Team.Id.BLUE]],
		"seconds_left": seconds_left,
		"round_winner": round_winner,
		"match_winner": match_winner,
		"half_time": half_time,
		"sides_swapped": sides_swapped,
		"roster": to_plain(roster),
		"pending_teams": to_plain(pending_teams),
		"economy": uses_economy(),
		"money": to_plain(money),
		"buy_seconds_left": get_buy_seconds_left(),
	}


static func to_plain(source: Dictionary) -> Dictionary:
	var plain := {}
	plain.merge(source)
	return plain


func broadcast() -> void:
	director.broadcast_match_state()
