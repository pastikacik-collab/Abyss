extends "res://tests/test_case.gd"
## Team Deathmatch money and buying: start money, round rewards, kill rewards by weapon,
## carry-over between rounds, buy time, limits, keeping gear when surviving, and the reset at half
## time.

const GAME_ROOT_STUB_SOURCE := """extends Node3D
func record_player_elimination(_killer_peer_id: int, _eliminated_peer_id: int) -> void:
	pass
func notify_player_eliminated(_peer_id: int) -> void:
	pass
func get_player_name(peer_id: int) -> String:
	return "Player%d" % peer_id
"""


func run_tests() -> Variant:
	await test_warmup_loadout_and_start_money()
	await test_buying()
	test_bought_guns_go_to_hand()
	test_buy_menu_shows_ammo()
	await test_rewards_and_carry_over()
	await test_half_time_reset()
	test_loss_bonus()
	await test_kill_money_by_weapon()
	await test_admin_prices()
	await test_admin_money()
	test_timed_deathmatch_has_no_shop()
	return true


func create_fixture() -> RefCounted:
	var fixture: RefCounted = (load("res://tests/world_fixture.gd") as GDScript).create(self, false)
	var stub := GDScript.new()
	stub.source_code = GAME_ROOT_STUB_SOURCE
	stub.reload()
	fixture.game_root.set_script(stub)
	add_zone(fixture.world, "RedSpawn", Team.Id.RED, Vector3(0.0, 0.0, -30.0))
	add_zone(fixture.world, "BlueSpawn", Team.Id.BLUE, Vector3(0.0, 0.0, 30.0))
	return fixture


func add_zone(world: Node3D, zone_name: String, team: Team.Id, center: Vector3) -> void:
	var zone := SpawnZone.new()
	zone.name = zone_name
	zone.team = team
	zone.size = Vector3(12.0, 3.0, 6.0)
	zone.position = center
	for index in range(3):
		var marker := Marker3D.new()
		marker.name = "Spawn%d" % index
		marker.position = Vector3(-2.0 + 2.0 * index, 1.15, 0.0)
		zone.add_child(marker)
	world.add_child(zone)


func start_tdm(fixture: RefCounted, peer_ids: Array[int], rounds_to_win: int = 8, round_limit: int = 15) -> TeamDeathmatchMode:
	var director: MatchDirector = fixture.match_director
	director.set_mode(MatchSettings.Mode.TEAM_DEATHMATCH)
	director.settings.freeze_seconds = 10
	director.settings.round_seconds = 115
	director.settings.rounds_to_win = rounds_to_win
	director.settings.round_limit = round_limit
	director.start_match()
	for peer_id in peer_ids:
		director.on_player_joined(peer_id)
	return director.mode as TeamDeathmatchMode


func kill(fixture: RefCounted, peer_id: int) -> void:
	fixture.match_director.eliminate_player(peer_id)
	fixture.players.eliminate_player(peer_id)


func carried(fixture: RefCounted, peer_id: int, item_id: String) -> int:
	var player: CharacterBody3D = fixture.players.get_player(peer_id)
	return (player.get_node("Equipment") as EquipmentController).count_carried(item_id) if player != null else -1


func next_round(tdm: TeamDeathmatchMode) -> void:
	await create_timer(0.35).timeout
	tdm.tick(tdm.phase_ends_msec)


func test_warmup_loadout_and_start_money() -> void:
	var fixture := create_fixture()
	var tdm := start_tdm(fixture, [10])
	expect(tdm.gives_starting_loadout(), "warmup hands out the free loadout")
	expect_eq(carried(fixture, 10, "rifle_ak74m"), 1, "a warmup player has the free rifle")
	fixture.match_director.on_player_joined(11)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.FREEZE, "round 1 starts")
	expect(not tdm.gives_starting_loadout(), "rounds hand out nothing")
	for peer_id in [10, 11]:
		expect_eq(carried(fixture, peer_id, "rifle_ak74m"), 0, "round 1 starts with empty pockets (%d)" % peer_id)
		expect_eq(carried(fixture, peer_id, "ammo_545"), 0, "and no ammo (%d)" % peer_id)
		expect_eq(carried(fixture, peer_id, TeamDeathmatchMode.ROUND_PISTOL_ID), 1, "but the free round pistol (%d)" % peer_id)
		var inventory := fixture.players.get_player(peer_id).get_node("Inventory") as ItemContainer
		expect_eq(inventory.get_slot_item(2), TeamDeathmatchMode.ROUND_PISTOL_ID, "in the pistol slot (%d)" % peer_id)
		expect(inventory.get_slot_instance_id(2) > 0, "with an instance id (%d)" % peer_id)
		expect_eq(tdm.get_money(peer_id), TeamDeathmatchMode.START_MONEY, "everyone starts with the start money")
	var state := tdm.get_match_state()
	expect(bool(state.economy), "the state says rounds have a shop")
	expect_eq(int((state.money as Dictionary)[10]), TeamDeathmatchMode.START_MONEY, "the state carries the money")
	expect(float(state.buy_seconds_left) > 10.0, "buy time covers the freeze time and a bit more")
	fixture.dispose()


func test_buying() -> void:
	var fixture := create_fixture()
	var tdm := start_tdm(fixture, [10, 11])
	expect_eq(tdm.handle_buy(10, "pistol_glock17"), "", "a pistol can be bought in the freeze time")
	expect_eq(carried(fixture, 10, "pistol_glock17"), 1, "the pistol is carried")
	expect_eq(tdm.get_money(10), TeamDeathmatchMode.START_MONEY - 700, "and paid for")
	var backpack := fixture.players.get_player(10).get_node("Backpack") as SpatialContainer
	var inventory := fixture.players.get_player(10).get_node("Inventory") as ItemContainer
	var equipment := fixture.players.get_player(10).get_node("Equipment") as EquipmentController
	expect_eq(inventory.get_slot_item(2), "pistol_glock17", "the bought pistol takes the pistol slot")
	expect(inventory.get_slot_instance_id(2) > 0, "with a real instance id")
	expect_eq(inventory.selected_slot, 2, "and is selected")
	expect_eq(equipment.get_current().item.id, "pistol_glock17", "it's in hand")
	expect_eq(backpack.count_item(TeamDeathmatchMode.ROUND_PISTOL_ID), 1, "the round pistol moves to the backpack")
	expect_eq(tdm.handle_buy(10, "pistol_glock17"), "Not enough money", "too poor for a second")
	expect_eq(tdm.handle_buy(10, TeamDeathmatchMode.ROUND_PISTOL_ID), "Not for sale", "the round pistol is not for sale")
	tdm.add_money(10, 100)
	expect_eq(tdm.handle_buy(10, "ammo_545"), "", "ammo can be bought")
	expect_eq(carried(fixture, 10, "ammo_545"), 30, "a box of 30")
	expect_eq(backpack.count_item("ammo_545"), 30, "ammo goes in the backpack")
	expect_eq(tdm.handle_buy(10, "ammo_545"), "", "a second box")
	var ammo_stacks := backpack.items.filter(func(placed: SpatialItem) -> bool: return placed.item_id == "ammo_545")
	expect_eq(ammo_stacks.size(), 1, "tops up the same stack")
	expect_eq(tdm.get_money(10), TeamDeathmatchMode.START_MONEY - 700 + 100 - 200, "two boxes paid for")
	expect_eq(tdm.handle_buy(10, "unknown_item"), "Not for sale", "unknown items are refused")

	# Six frags cost more than the start money; the carry limit is what matters here.
	tdm.add_money(11, 3000)
	for index in range(6):
		expect_eq(tdm.handle_buy(11, "grenade_frag"), "", "frag %d" % (index + 1))
	expect_eq(tdm.handle_buy(11, "grenade_frag"), "You can't carry more", "the frag limit is 6")
	expect_eq(carried(fixture, 11, "grenade_frag"), 6, "six frags carried")
	var blue_backpack := fixture.players.get_player(11).get_node("Backpack") as SpatialContainer
	expect_eq(blue_backpack.count_item("grenade_frag"), 6, "grenades go in the backpack")
	expect_eq(blue_backpack.items.size(), 1, "in one stack")
	expect_eq(tdm.handle_buy(11, "grenade_smoke"), "", "a smoke")
	expect_eq(tdm.get_money(11), TeamDeathmatchMode.START_MONEY + 3000 - 6 * 400 - 300, "six frags at $400 and a smoke paid for")

	var before_armor := tdm.get_money(11)
	expect_eq(tdm.handle_buy(11, "body_armor"), "", "body armor can be bought")
	expect_eq(tdm.get_money(11), before_armor - 1000, "for $1000")
	expect((fixture.players.get_player(11).get_node("Armor") as ArmorComponent).get_durability("torso") > 0.0, "and is worn at once")
	tdm.add_money(11, 1000)
	expect_eq(tdm.handle_buy(11, "body_armor"), "You can't carry more", "one at a time")
	var blue_armor := fixture.players.get_player(11).get_node("Armor") as ArmorComponent
	blue_armor.absorb("torso", 75.0)
	expect_eq(tdm.handle_buy(11, "body_armor"), "", "destroyed armor can be replaced")
	expect_near(blue_armor.get_durability("torso"), 75.0, 0.01, "with a new one")
	expect_eq(carried(fixture, 11, "body_armor"), 1, "which takes its place")
	tdm.add_money(11, 1000)
	var before_helmet := tdm.get_money(11)
	expect_eq(tdm.handle_buy(11, "helmet"), "", "a helmet can be bought too")
	expect_eq(tdm.get_money(11), before_helmet - 600, "for $600")
	expect_near((fixture.players.get_player(11).get_node("Armor") as ArmorComponent).get_durability("head"), 50.0, 0.01, "and is worn at once")

	tdm.tick(tdm.phase_ends_msec)
	expect_eq(tdm.round_phase, TeamDeathmatchMode.RoundPhase.LIVE, "live")
	expect_eq(tdm.handle_buy(11, "grenade_smoke"), "", "buying still works early in the live round")
	tdm.live_started_msec -= (TeamDeathmatchMode.BUY_SECONDS_AFTER_FREEZE + 1) * 1000
	expect_eq(tdm.get_buy_seconds_left(), -1.0, "the buy time runs out")
	expect_eq(tdm.handle_buy(11, "ammo_556"), "Buy time is over", "no buying after it")

	kill(fixture, 10)
	await process_frame
	expect_eq(tdm.handle_buy(10, "ammo_545"), "Buy time is over", "dead players can't buy either")
	fixture.dispose()


func test_bought_guns_go_to_hand() -> void:
	var fixture := create_fixture()
	var tdm := start_tdm(fixture, [10, 11])
	var player: CharacterBody3D = fixture.players.get_player(10)
	var inventory := player.get_node("Inventory") as ItemContainer
	var equipment := player.get_node("Equipment") as EquipmentController
	var backpack := player.get_node("Backpack") as SpatialContainer
	tdm.add_money(10, 8000)
	inventory.select_slot(2)
	expect_eq(tdm.handle_buy(10, "rifle_ak74m"), "", "a rifle is bought")
	expect_eq(inventory.get_slot_item(0), "rifle_ak74m", "into the first free main slot")
	expect_eq(inventory.selected_slot, 0, "and selected, though the pistol was in hand")
	expect_eq(equipment.get_current().item.id, "rifle_ak74m", "the rifle is in hand")
	expect_eq(tdm.handle_buy(10, "rifle_ar15"), "", "a second rifle")
	expect_eq(inventory.get_slot_item(1), "rifle_ar15", "takes the other free main slot")
	expect_eq(inventory.get_slot_item(0), "rifle_ak74m", "the first one stays")
	expect_eq(equipment.get_current().item.id, "rifle_ar15", "the new one is in hand")
	expect_eq(tdm.handle_buy(10, "smg_mp5sd"), "", "a third main gun")
	expect_eq(inventory.get_slot_item(1), "smg_mp5sd", "replaces the main gun in hand")
	expect_eq(inventory.get_slot_item(0), "rifle_ak74m", "and leaves the other alone")
	expect_eq(backpack.count_item("rifle_ar15"), 1, "the replaced gun goes to the backpack")
	expect_eq(equipment.get_current().item.id, "smg_mp5sd", "the new gun is in hand")
	expect_eq(tdm.handle_buy(10, "grenade_frag"), "", "a grenade")
	expect_eq(inventory.selected_slot, 1, "doesn't change what's in hand")
	fixture.dispose()


func test_rewards_and_carry_over() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var tdm := start_tdm(fixture, [10, 11])
	tdm.handle_buy(10, "pistol_glock17")
	tdm.handle_buy(10, "ammo_9mm")
	tdm.handle_buy(11, "pistol_glock17")
	tdm.tick(tdm.phase_ends_msec)
	director.record_kill(10, 11, director.get_kill_credit(10, 11), "pistol_glock17")
	kill(fixture, 11)
	await process_frame
	expect_eq(tdm.round_winner, Team.Id.RED, "Red wins round 1")
	var red_money := TeamDeathmatchMode.START_MONEY - 800 + TeamDeathmatchMode.PISTOL_KILL_MONEY + TeamDeathmatchMode.ROUND_WIN_MONEY
	expect_eq(tdm.get_money(10), red_money, "the winner gets the pistol kill and the win money")
	expect_eq(tdm.get_money(11), TeamDeathmatchMode.START_MONEY - 700 + TeamDeathmatchMode.ROUND_LOSS_MONEY, "the loser gets the loss money")

	await next_round(tdm)
	expect_eq(tdm.round_number, 2, "round 2")
	expect_eq(tdm.get_money(10), red_money, "money carries over to the next round")
	expect_eq(carried(fixture, 10, "pistol_glock17"), 1, "the survivor keeps the pistol")
	expect_eq(carried(fixture, 10, "ammo_9mm"), 30, "and the ammo")
	expect_eq(carried(fixture, 11, "pistol_glock17"), 0, "the dead player lost theirs")
	expect_eq(carried(fixture, 10, TeamDeathmatchMode.ROUND_PISTOL_ID), 1, "the survivor gets no second round pistol")
	expect_eq(carried(fixture, 11, TeamDeathmatchMode.ROUND_PISTOL_ID), 1, "the dead player gets a new one")

	tdm.add_money(10, 100000)
	expect_eq(tdm.get_money(10), TeamDeathmatchMode.MAX_MONEY, "money is capped")
	fixture.dispose()


func test_half_time_reset() -> void:
	var fixture := create_fixture()
	var tdm := start_tdm(fixture, [10, 11], 3, 4)
	tdm.handle_buy(10, "pistol_glock17")
	for round_index in range(2):
		tdm.tick(tdm.phase_ends_msec)
		tdm.tick(tdm.phase_ends_msec)
		if round_index == 0:
			await next_round(tdm)
	expect(tdm.half_time, "round 2 of 4 ends the first half")
	expect(tdm.get_money(10) != TeamDeathmatchMode.START_MONEY, "money changed during the half")
	await next_round(tdm)
	expect(tdm.sides_swapped, "sides switched")
	for peer_id in [10, 11]:
		expect_eq(tdm.get_money(peer_id), TeamDeathmatchMode.START_MONEY, "money resets at half time (%d)" % peer_id)
		expect_eq(carried(fixture, peer_id, "pistol_glock17"), 0, "and so do the items (%d)" % peer_id)
	fixture.dispose()


## Pays one round's rewards from empty pockets and returns what the player got.
func paid_for_round(tdm: TeamDeathmatchMode, peer_id: int, winning_team: int) -> int:
	for id in tdm.money.keys():
		tdm.money[id] = 0
	tdm.pay_round_rewards(winning_team)
	return tdm.get_money(peer_id)


func test_loss_bonus() -> void:
	var fixture := create_fixture()
	var tdm := start_tdm(fixture, [10, 11])
	expect_eq(tdm.get_team_for_player(10), Team.Id.RED, "10 plays Red")
	expect_eq(tdm.get_team_for_player(11), Team.Id.BLUE, "11 plays Blue")
	var expected_losses: Array[int] = [1600, 1800, 2000, 2200, 2200]
	for index in range(expected_losses.size()):
		expect_eq(paid_for_round(tdm, 11, Team.Id.RED), expected_losses[index], "loss %d in a row pays %d" % [index + 1, expected_losses[index]])
	expect_eq(tdm.get_money(10), TeamDeathmatchMode.ROUND_WIN_MONEY, "the winners get the win money")
	expect_eq(tdm.loss_streaks[Team.Id.BLUE], 5, "Blue lost five in a row")

	expect_eq(paid_for_round(tdm, 11, Team.Id.BLUE), TeamDeathmatchMode.ROUND_WIN_MONEY, "Blue wins one")
	expect_eq(tdm.loss_streaks[Team.Id.BLUE], 0, "a win resets the streak")
	expect_eq(tdm.get_money(10), 1600, "Red's first loss pays the base")
	expect_eq(paid_for_round(tdm, 10, Team.Id.NONE), 1800, "a draw counts as a further loss for Red")
	expect_eq(tdm.get_money(11), 1600, "and as a first loss for Blue")

	tdm.reset_money()
	expect_eq(tdm.loss_streaks[Team.Id.RED], 0, "a money reset (first round, half time) clears the streaks")
	expect_eq(tdm.loss_streaks[Team.Id.BLUE], 0, "for both teams")
	fixture.dispose()


## A kill pays by what made it: pistol 500, SMG 600, a rifle (or anything else) 300, a grenade or
## a knife 1000.
func test_kill_money_by_weapon() -> void:
	expect_eq(TeamDeathmatchMode.get_kill_money_key("pistol_makarov"), TeamDeathmatchMode.MONEY_KILL_PISTOL, "the Makarov is a pistol")
	expect_eq(TeamDeathmatchMode.get_kill_money_key("pistol_glock17"), TeamDeathmatchMode.MONEY_KILL_PISTOL, "so is the Glock")
	expect_eq(TeamDeathmatchMode.get_kill_money_key("smg_mp5sd"), TeamDeathmatchMode.MONEY_KILL_SMG, "the MP5 is an SMG")
	expect_eq(TeamDeathmatchMode.get_kill_money_key("rifle_ak74m"), TeamDeathmatchMode.MONEY_KILL_RIFLE, "the AK is a big gun")
	expect_eq(TeamDeathmatchMode.get_kill_money_key("rifle_ar15"), TeamDeathmatchMode.MONEY_KILL_RIFLE, "so is the AR-15")
	expect_eq(TeamDeathmatchMode.get_kill_money_key("grenade"), TeamDeathmatchMode.MONEY_KILL_GRENADE, "a frag blast")
	expect_eq(TeamDeathmatchMode.get_kill_money_key("launcher"), TeamDeathmatchMode.MONEY_KILL_RIFLE, "a rocket pays like a big gun")
	expect_eq(TeamDeathmatchMode.get_kill_money_key("knife_m9"), TeamDeathmatchMode.MONEY_KILL_KNIFE, "the knife")
	expect_eq(TeamDeathmatchMode.get_kill_money_key(""), TeamDeathmatchMode.MONEY_KILL_RIFLE, "and so does a kill of unknown cause")

	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var tdm := start_tdm(fixture, [10, 11, 12, 13])
	tdm.tick(tdm.phase_ends_msec)
	var enemy := 11 if tdm.get_team_for_player(11) != tdm.get_team_for_player(10) else 12
	var paid := {
		"pistol_makarov": TeamDeathmatchMode.PISTOL_KILL_MONEY,
		"smg_mp5sd": TeamDeathmatchMode.SMG_KILL_MONEY,
		"rifle_ak74m": TeamDeathmatchMode.RIFLE_KILL_MONEY,
		"grenade": TeamDeathmatchMode.GRENADE_KILL_MONEY,
		"knife_m9": TeamDeathmatchMode.KNIFE_KILL_MONEY,
	}
	for source: String in paid:
		var before := tdm.get_money(10)
		director.record_kill(10, enemy, director.get_kill_credit(10, enemy), source)
		expect_eq(tdm.get_money(10) - before, int(paid[source]), "a kill with %s pays $%d" % [source, int(paid[source])])
	var teammate := 13 if tdm.get_team_for_player(13) == tdm.get_team_for_player(10) else 12
	var money_before := tdm.get_money(10)
	director.record_kill(10, teammate, director.get_kill_credit(10, teammate), "grenade")
	expect_eq(tdm.get_money(10), maxi(money_before - TeamDeathmatchMode.TEAM_KILL_MONEY, 0), "a team kill is still fined, whatever made it")

	# A real hit: the source travels with it and the registry reads it when the player dies.
	var victim: CharacterBody3D = fixture.players.get_player(enemy)
	var head: Area3D = null
	for node in victim.find_children("*", "Area3D", true, false):
		if node.is_in_group("player_hitboxes") and CombatService.get_hitbox_body_part(node) == "head":
			head = node as Area3D
	expect(head != null, "the victim has a head hitbox")
	# A hit that doesn't say what made it (the knife's) counts as what the attacker holds.
	var attacker_inventory := fixture.players.get_player(10).get_node("Inventory") as ItemContainer
	for slot in range(attacker_inventory.slots.size()):
		if attacker_inventory.get_slot_item(slot) == TeamDeathmatchMode.ROUND_PISTOL_ID:
			attacker_inventory.select_slot(slot)
	var held := fixture.combat_service.get_held_source(10) as String
	expect(not held.is_empty(), "the attacker holds something (%s)" % held)
	if head != null:
		fixture.combat_service.apply_hitbox_damage(head, 1.0, 10)
		expect_eq(CombatService.get_last_hit_source(victim), held, "a hit with no source is put down to it")
		expect(fixture.combat_service.apply_hitbox_damage(head, 1000.0, 10, INF, "smg_mp5sd"), "an SMG headshot lands")
		expect_eq(CombatService.get_last_hit_source(victim), "", "the dead body forgets what hit it")
		expect_eq(fixture.players.last_kill_source, "smg_mp5sd", "the kill is known to be an SMG kill")
	fixture.dispose()


func test_admin_prices() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var states: Array[Dictionary] = []
	director.match_state_changed.connect(func(state: Dictionary) -> void: states.append(state))
	var tdm := start_tdm(fixture, [10, 11])
	expect_eq(director.get_item_price("grenade_frag"), 400, "frags cost their own price")
	expect_eq(int((states.back().prices as Dictionary)["grenade_frag"]), 400, "the state carries the prices")
	expect(not (states.back().prices as Dictionary).has("rpg_7"), "items without a price are not listed")

	expect(director.set_item_price("pistol_glock17", 500), "the admin changes the pistol's price mid-round")
	expect_eq(int((states.back().prices as Dictionary)["pistol_glock17"]), 500, "everyone hears the new price")
	expect_eq(director.get_price_from_state("pistol_glock17"), 500, "clients read it from the state")
	expect_eq(tdm.handle_buy(10, "pistol_glock17"), "", "the pistol at the new price")
	expect_eq(tdm.get_money(10), TeamDeathmatchMode.START_MONEY - 500, "is charged the new price")

	director.set_item_price("grenade_smoke", 0)
	expect_eq(tdm.handle_buy(10, "grenade_smoke"), "", "a free smoke")
	expect_eq(tdm.get_money(10), TeamDeathmatchMode.START_MONEY - 500, "costs nothing")
	director.set_item_price("grenade_frag", 999999)
	expect_eq(director.get_item_price("grenade_frag"), MatchDirector.MAX_PRICE, "prices are capped")
	expect(not director.set_item_price("unknown_item", 5), "items not for sale can't be priced")

	director.set_item_price("pistol_glock17", 700)
	expect(not director.price_overrides.has("pistol_glock17"), "the item's own price clears the override")
	director.reset_item_prices()
	expect(director.price_overrides.is_empty(), "reset puts every price back")
	expect_eq(director.get_item_price("grenade_smoke"), 300, "smokes cost $300 again")
	fixture.dispose()


func test_admin_money() -> void:
	var fixture := create_fixture()
	var director: MatchDirector = fixture.match_director
	var states: Array[Dictionary] = []
	director.match_state_changed.connect(func(state: Dictionary) -> void: states.append(state))
	var tdm := start_tdm(fixture, [10, 11])
	expect_eq(director.get_money_setting(TeamDeathmatchMode.MONEY_KILL_RIFLE), TeamDeathmatchMode.RIFLE_KILL_MONEY, "a rifle kill pays the default")
	expect_eq(int((states.back().money_settings as Dictionary)["kill_rifle"]), TeamDeathmatchMode.RIFLE_KILL_MONEY, "the state carries the money rules")
	expect_eq((states.back().money_settings as Dictionary).size(), TeamDeathmatchMode.MONEY_SETTINGS.size(), "all of them")

	expect(director.set_money_setting(&"kill_rifle", 1000), "the admin raises the rifle kill money mid-round")
	expect(director.set_money_setting(&"round_win", 500), "and lowers the win money")
	expect(director.set_money_setting(&"round_loss", 50), "and the loss money")
	expect(director.set_money_setting(&"team_kill", 0), "and drops the team kill fine")
	expect_eq(int((states.back().money_settings as Dictionary)["kill_rifle"]), 1000, "everyone hears it")
	expect(not director.set_money_setting(&"bogus", 5), "unknown rules are refused")
	tdm.tick(tdm.phase_ends_msec)
	director.record_kill(10, 11, director.get_kill_credit(10, 11), "rifle_ak74m")
	kill(fixture, 11)
	await process_frame
	var start := TeamDeathmatchMode.START_MONEY
	expect_eq(tdm.get_money(10), start + 1000 + 500, "the new kill and win money are paid")
	expect_eq(tdm.get_money(11), start + 50, "and the new loss money")

	director.set_money_setting(&"max", 2000)
	tdm.add_money(10, 1)
	expect_eq(tdm.get_money(10), 2000, "a lower cap trims money at the next payment")
	director.set_money_setting(&"start", 5000)
	tdm.reset_money()
	expect_eq(tdm.get_money(11), 2000, "a reset gives the new starting money, up to the cap")
	director.set_money_setting(&"max", 999999)
	expect_eq(director.get_money_setting(&"max"), MatchDirector.MAX_PRICE, "amounts are capped")
	director.set_money_setting(&"kill_rifle", TeamDeathmatchMode.RIFLE_KILL_MONEY)
	expect(not director.money_overrides.has(&"kill_rifle"), "the default clears the override")
	director.reset_money_settings()
	expect(director.money_overrides.is_empty(), "reset puts every rule back")
	expect_eq(director.get_money_setting(&"start"), TeamDeathmatchMode.START_MONEY, "starting money is the default again")
	fixture.dispose()


func test_timed_deathmatch_has_no_shop() -> void:
	var mode := TimedDeathmatchMode.new()
	expect(not mode.uses_economy(), "Timed Deathmatch has no money")
	expect(mode.gives_starting_loadout(), "and hands out the free loadout")
	expect_eq(mode.handle_buy(10, "rifle_ak74m"), "Nothing to buy in this mode", "and refuses purchases")
	mode.free()


func test_buy_menu_shows_ammo() -> void:
	var expected := {
		"rifle_ak74m": "5.45",
		"rifle_ar15": "5.56",
		"smg_mp5sd": "9mm",
		"pistol_glock17": "9mm",
		"pistol_makarov": "9x18mm",
		"launcher_rpg7": "1 rocket, loaded",
		"grenade_frag": "",
		"ammo_545": "",
		"body_armor": "",
	}
	for item_id: String in expected:
		expect_eq(BuyMenu.get_ammo_text(ItemRegistry.get_item(item_id)), expected[item_id], "ammo line for %s" % item_id)
	var ak := ItemRegistry.get_item("rifle_ak74m")
	expect_eq(BuyMenu.get_name_text(ak), "AK-74M", "single items just show their name")
	expect_eq(BuyMenu.get_name_text(ItemRegistry.get_item("ammo_545")), "5.45 ×30", "boxes show how many are in one")
	expect_eq(BuyMenu.get_count_text(ak, 0), "0/1", "with how many the player has and can have")
	var row := BuyMenuRow.new(ak, BuyMenu.get_ammo_text(ak))
	row.update_state(2900, "0/1", false, true)
	expect_eq(row.price_label.text, "$2900", "the line shows the price")
	expect(row.disabled and row.is_crossed_out, "crossed out when it's too expensive")
	row.update_state(2900, "0/1", true, false)
	expect(not row.disabled and not row.is_crossed_out, "and not once there's enough money")
	row.free()
	for item in BuyMenu.get_items_for_sale(ItemDefinition.Kind.FIREARM):
		expect(not BuyMenu.get_ammo_text(item).is_empty(), "every gun for sale shows its ammo (%s)" % item.id)
