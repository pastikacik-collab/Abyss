class_name MatchDirector
extends Node
## Server-side owner of the match: its phase, which players are in play, and the active GameMode.
## Gameplay code reports events here; the mode decides teams, damage rules and who wins.

signal phase_changed(new_phase: Phase)
signal match_finished(winning_team_id: int, reason: String)
signal mode_changed(new_mode: GameMode)
## Server: a match (re)started. GameRoot resets kills and deaths.
signal match_started
## Every peer: the server sent a new match state (see GameMode.get_match_state).
signal match_state_changed(state: Dictionary)
## The buyer's peer: the server's answer to a buy request. reason is "" when it went through.
signal buy_result_received(item_id: String, reason: String)

enum Phase { LOBBY, IN_PROGRESS, COMPLETE }

@export var settings: MatchSettings

var phase: Phase = Phase.LOBBY
var mode: GameMode
## Players alive in the current match, by team. Eliminated, extracted and departed players leave it.
var player_teams: Dictionary[int, int] = {}
## Every peer: the last match state from the server, and when it arrived (Time.get_ticks_msec()).
var match_state: Dictionary = {"mode": int(MatchSettings.Mode.SANDBOX)}
var match_state_received_msec := 0
## Server: prices the admin changed during the session, item id -> price. They outlive matches.
var price_overrides: Dictionary[String, int] = {}
## Server: money rules the admin changed during the session (TeamDeathmatchMode.MONEY_SETTINGS
## key -> amount). They outlive matches, like the prices.
var money_overrides: Dictionary[StringName, int] = {}

const MAX_PRICE := 20000


func _ready() -> void:
	if settings == null:
		settings = MatchSettings.new()
	if mode == null:
		set_mode(settings.mode)


## Replaces the active mode. Only before the match starts; returns false otherwise.
func set_mode(mode_id: MatchSettings.Mode) -> bool:
	if phase != Phase.LOBBY:
		return false
	settings.mode = mode_id
	if mode != null:
		if mode.get_mode_id() == mode_id:
			return true
		remove_child(mode)
		mode.queue_free()
	mode = create_mode(mode_id)
	mode.name = "Mode"
	mode.setup(self)
	add_child(mode)
	mode_changed.emit(mode)
	return true


static func create_mode(mode_id: MatchSettings.Mode) -> GameMode:
	match mode_id:
		MatchSettings.Mode.TEAM_DEATHMATCH:
			return TeamDeathmatchMode.new()
		MatchSettings.Mode.TIMED_DEATHMATCH:
			return TimedDeathmatchMode.new()
	return SandboxMode.new()


## peer_ids: the connected, named players taking part.
func start_match(peer_ids: Array[int] = []) -> bool:
	if not multiplayer.is_server() or phase != Phase.LOBBY:
		return false
	phase = Phase.IN_PROGRESS
	phase_changed.emit(phase)
	match_started.emit()
	mode.on_match_started(peer_ids)
	return true


## Server: back to the lobby with new settings and their mode, ready for start_match().
## Keeps the mode (and its teams) when the mode doesn't change.
func prepare_match(new_settings: MatchSettings) -> void:
	if not multiplayer.is_server():
		return
	phase = Phase.LOBBY
	player_teams.clear()
	var mode_id := new_settings.mode
	settings = new_settings
	set_mode(mode_id)


func _physics_process(_delta: float) -> void:
	if mode != null and multiplayer.has_multiplayer_peer() and multiplayer.is_server():
		mode.tick(Time.get_ticks_msec())


func finish_match(winning_team_id: int, reason: String) -> void:
	if phase == Phase.COMPLETE:
		return
	phase = Phase.COMPLETE
	phase_changed.emit(phase)
	match_finished.emit(winning_team_id, reason)


func reset_for_playtest() -> void:
	if not multiplayer.is_server():
		return
	phase = Phase.IN_PROGRESS
	player_teams.clear()
	mode.on_match_reset()
	phase_changed.emit(phase)


## Puts a spawned player in play. With no team given, the mode picks one.
func register_player(peer_id: int, team_id: int = -1) -> void:
	if not multiplayer.is_server() or phase == Phase.COMPLETE:
		return
	if team_id < 0:
		team_id = mode.assign_team(peer_id, player_teams.size())
	player_teams[peer_id] = team_id
	mode.on_player_registered(peer_id, team_id)


## A player disconnected.
func remove_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	var team_id := get_team_for_player(peer_id)
	var was_in_play := player_teams.erase(peer_id)
	mode.on_player_left(peer_id, team_id, was_in_play)


func eliminate_player(peer_id: int) -> void:
	if not multiplayer.is_server() or not player_teams.has(peer_id):
		return
	var team_id: int = player_teams[peer_id]
	player_teams.erase(peer_id)
	mode.on_player_eliminated(peer_id, team_id)


func mark_player_extracted(peer_id: int) -> void:
	if not multiplayer.is_server() or not player_teams.has(peer_id):
		return
	var team_id: int = player_teams[peer_id]
	player_teams.erase(peer_id)
	mode.on_player_extracted(peer_id, team_id)


## A named player connected. True when GameRoot should spawn them now.
func on_player_joined(peer_id: int) -> bool:
	if not multiplayer.is_server():
		return false
	return mode.on_player_joined(peer_id)


func set_player_team(peer_id: int, team_id: int) -> bool:
	return multiplayer.is_server() and mode.set_player_team(peer_id, team_id)


func shuffle_teams() -> bool:
	return multiplayer.is_server() and mode.shuffle_teams()


func get_next_teams() -> Dictionary:
	return mode.get_next_teams()


func has_fixed_teams() -> bool:
	return mode.has_fixed_teams()


func allows_playtest_controls() -> bool:
	return mode.allows_playtest_controls()


## Server: sends the mode's state to every peer (and to itself).
func broadcast_match_state() -> void:
	if multiplayer.has_multiplayer_peer() and multiplayer.is_server():
		receive_match_state.rpc(build_match_state())


## The mode's state plus match-wide options every peer needs.
func build_match_state() -> Dictionary:
	var state := mode.get_match_state()
	state["debug_projectiles"] = settings.debug_projectiles
	state["map"] = settings.map
	state["prices"] = get_prices()
	state["money_settings"] = get_money_settings()
	return state


## Server: turns the debug bullet trails on or off for everyone, without restarting the match.
func set_debug_projectiles(enabled: bool) -> void:
	if not multiplayer.is_server():
		return
	settings.debug_projectiles = enabled
	broadcast_match_state()


## True when bullets should draw debug trails and impact spheres (from the server's state).
func is_debug_projectiles_on() -> bool:
	return bool(match_state.get("debug_projectiles", false))


## Server: sends the state to one peer, e.g. a player who just joined.
func send_match_state_to(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	if peer_id == multiplayer.get_unique_id():
		receive_match_state(build_match_state())
	elif multiplayer.get_peers().has(peer_id):
		receive_match_state.rpc_id(peer_id, build_match_state())


@rpc("authority", "call_local", "reliable")
func receive_match_state(state: Dictionary) -> void:
	match_state = state
	match_state_received_msec = Time.get_ticks_msec()
	match_state_changed.emit(state)


## Every peer: seconds left in the current phase, counted down since the state arrived. -1 if none.
func get_phase_seconds_left() -> float:
	var seconds := float(match_state.get("seconds_left", -1.0))
	if seconds < 0.0:
		return -1.0
	return maxf(seconds - float(Time.get_ticks_msec() - match_state_received_msec) / 1000.0, 0.0)


func is_team_mode_state() -> bool:
	return MatchSettings.is_team_mode(int(match_state.get("mode", MatchSettings.Mode.SANDBOX)))


## Every peer: dead players come straight back instead of waiting for the next round.
func is_instant_respawn_state() -> bool:
	return bool(match_state.get("instant_respawn", false))


func get_team_for_player(peer_id: int) -> int:
	return mode.get_team_for_player(peer_id)


func assign_team(peer_id: int, slot: int) -> int:
	return mode.assign_team(peer_id, slot)


func get_player_color(peer_id: int, team_id: int) -> Color:
	return mode.get_player_color(peer_id, team_id)


func can_damage(attacker_peer_id: int, victim_peer_id: int) -> bool:
	return mode.can_damage(attacker_peer_id, victim_peer_id)


func get_kill_credit(killer_peer_id: int, victim_peer_id: int) -> int:
	return mode.get_kill_credit(killer_peer_id, victim_peer_id)


## Server: a named player killed another. credit is what get_kill_credit() gave the killer;
## source is what killed them (see CombatService.LAST_HIT_META).
func record_kill(killer_peer_id: int, victim_peer_id: int, credit: int, source: String = "") -> void:
	if multiplayer.is_server():
		mode.on_kill(killer_peer_id, victim_peer_id, credit, source)


func allows_bots() -> bool:
	return mode.allows_bots()


# --- Buying -------------------------------------------------------------------------------------

## Client (or host): asks the server for one purchase of an item.
func send_buy(item_id: String) -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	if multiplayer.is_server():
		receive_buy_result(item_id, mode.handle_buy(multiplayer.get_unique_id(), item_id))
	else:
		request_buy.rpc_id(1, item_id)


@rpc("any_peer", "call_remote", "reliable")
func request_buy(item_id: String) -> void:
	if not multiplayer.is_server():
		return
	var peer_id := multiplayer.get_remote_sender_id()
	receive_buy_result.rpc_id(peer_id, item_id, mode.handle_buy(peer_id, item_id))


@rpc("authority", "call_remote", "reliable")
func receive_buy_result(item_id: String, reason: String) -> void:
	buy_result_received.emit(item_id, reason)


## Every peer: a player's money from the server's state, -1 when the mode has no money.
func get_money_from_state(peer_id: int) -> int:
	if not bool(match_state.get("economy", false)):
		return -1
	var money: Dictionary = match_state.get("money", {})
	return int(money.get(peer_id, get_money_setting(TeamDeathmatchMode.MONEY_START)))


## Every peer: seconds left to buy, counted down since the state arrived. -1 when the shop is shut.
func get_buy_seconds_left() -> float:
	var seconds := float(match_state.get("buy_seconds_left", -1.0))
	if seconds < 0.0:
		return -1.0
	var left := seconds - float(Time.get_ticks_msec() - match_state_received_msec) / 1000.0
	return left if left > 0.0 else -1.0


# --- Prices -------------------------------------------------------------------------------------

## Server: what an item costs now: the admin's price, else the item's own. Items whose own price is
## 0 are never for sale, so they always answer 0.
func get_item_price(item_id: String) -> int:
	var item := ItemRegistry.get_item(item_id)
	if item == null or item.price <= 0:
		return 0
	return int(price_overrides.get(item_id, item.price))


## Server: item id -> price for everything for sale.
func get_prices() -> Dictionary:
	var prices := {}
	for item in ItemRegistry.get_all():
		if item.price > 0:
			prices[item.id] = get_item_price(item.id)
	return prices


## Server (admin): sets an item's price for the rest of the session and tells everyone. A price
## equal to the item's own clears the override. False for items not for sale.
func set_item_price(item_id: String, price: int) -> bool:
	if not multiplayer.is_server():
		return false
	var item := ItemRegistry.get_item(item_id)
	if item == null or item.price <= 0:
		return false
	price = clampi(price, 0, MAX_PRICE)
	if price == item.price:
		price_overrides.erase(item_id)
	else:
		price_overrides[item_id] = price
	broadcast_match_state()
	return true


## Server (admin): every item back to its own price.
func reset_item_prices() -> void:
	if not multiplayer.is_server():
		return
	price_overrides.clear()
	broadcast_match_state()


# --- Money rules --------------------------------------------------------------------------------

## A money rule's default, or -1 for a key that isn't one.
static func get_money_setting_default(key: StringName) -> int:
	for setting in TeamDeathmatchMode.MONEY_SETTINGS:
		if setting.key == key:
			return int(setting.default)
	return -1


## Server: a money rule's amount now: the admin's value, else the default.
func get_money_setting(key: StringName) -> int:
	return int(money_overrides.get(key, get_money_setting_default(key)))


## Server: key (as a String, for the match state) -> amount for every money rule.
func get_money_settings() -> Dictionary:
	var result := {}
	for setting in TeamDeathmatchMode.MONEY_SETTINGS:
		result[String(setting.key)] = get_money_setting(setting.key)
	return result


## Server (admin): changes a money rule for the rest of the session and tells everyone. It counts
## from the next payment: a new starting amount applies at the next reset (first round, half
## time) and to players who join; a lower cap trims money at the next payment. A value equal to
## the default clears the override. False for unknown keys.
func set_money_setting(key: StringName, amount: int) -> bool:
	if not multiplayer.is_server():
		return false
	var default_amount := get_money_setting_default(key)
	if default_amount < 0:
		return false
	amount = clampi(amount, 0, MAX_PRICE)
	if amount == default_amount:
		money_overrides.erase(key)
	else:
		money_overrides[key] = amount
	broadcast_match_state()
	return true


## Server (admin): every money rule back to its default.
func reset_money_settings() -> void:
	if not multiplayer.is_server():
		return
	money_overrides.clear()
	broadcast_match_state()


## Every peer: an item's price from the server's state (its own price before any state arrives).
func get_price_from_state(item_id: String) -> int:
	var prices: Dictionary = match_state.get("prices", {})
	if prices.has(item_id):
		return int(prices[item_id])
	var item := ItemRegistry.get_item(item_id)
	return item.price if item != null else 0


## Server: whether a body spawning now gets the free starting items.
func gives_starting_loadout() -> bool:
	return mode == null or mode.gives_starting_loadout()


func has_extraction_and_zone() -> bool:
	return mode.has_extraction_and_zone()
