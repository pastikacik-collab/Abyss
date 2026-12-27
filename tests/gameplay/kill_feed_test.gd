extends "res://tests/test_case.gd"
## The kill feed: who killed whom, in team colours, newest at the bottom, only the last few, and
## each kill gone after a few seconds.


func run_tests() -> Variant:
	await test_entries()
	await test_limit_and_expiry()
	return true


func get_label(entry: Node, label_name: String) -> Label:
	return entry.get_child(0).get_node_or_null(label_name) as Label


func test_entries() -> void:
	var feed := KillFeed.new()
	root.add_child(feed)
	await process_frame
	feed.add_kill("Ana", Team.Id.RED, "Boris", Team.Id.BLUE)
	expect_eq(feed.get_entry_count(), 1, "a kill shows")
	var entry := feed.entries.get_child(0)
	var killer := get_label(entry, "Killer")
	var victim := get_label(entry, "Victim")
	expect_eq(killer.text, "Ana", "with the killer's name")
	expect_eq(victim.text, "Boris", "and who died")
	expect_eq(get_label(entry, "Separator").text, KillFeed.SEPARATOR, "between them a mark")
	expect_eq(killer.get_theme_color("font_color"), FieldKit.get_hud_color(Team.Id.RED), "the killer in Red's colour")
	expect_eq(victim.get_theme_color("font_color"), FieldKit.get_hud_color(Team.Id.BLUE), "the victim in Blue's")
	expect(entry.get_theme_stylebox("panel") is StyleBoxEmpty, "with no paper behind them")
	expect_eq(entry.get_child(0).get_child_count(), 3, "nothing else: no weapon, no headshot")

	feed.add_kill("Ana", Team.Id.RED, "Cyril", Team.Id.RED)
	var team_kill := feed.entries.get_child(1)
	expect_eq(get_label(team_kill, "Victim").get_theme_color("font_color"), FieldKit.get_hud_color(Team.Id.RED), "a team kill shows both in the same colour")
	expect_eq(get_label(feed.entries.get_child(1), "Victim").text, "Cyril", "the newest kill is at the bottom")

	feed.add_kill("", Team.Id.NONE, "Dana", Team.Id.BLUE)
	var no_killer := feed.entries.get_child(2)
	expect(get_label(no_killer, "Killer") == null, "a death nobody gets the kill for has no killer")
	expect(get_label(no_killer, "Separator") == null, "and no mark")
	expect_eq(get_label(no_killer, "Victim").text, "Dana", "only who died")
	feed.add_kill("Eva", Team.Id.NONE, "Fero", Team.Id.NONE)
	expect_eq(get_label(feed.entries.get_child(3), "Killer").get_theme_color("font_color"), FieldKit.COLOR_LIGHT_TEXT, "players without a team are in plain light text")
	feed.clear()
	expect_eq(feed.get_entry_count(), 0, "the feed can be cleared")
	feed.queue_free()


func test_limit_and_expiry() -> void:
	var feed := KillFeed.new()
	root.add_child(feed)
	await process_frame
	for index in range(KillFeed.MAX_ENTRIES + 2):
		feed.add_kill("Killer %d" % index, Team.Id.RED, "Victim %d" % index, Team.Id.BLUE)
	expect_eq(feed.get_entry_count(), KillFeed.MAX_ENTRIES, "only the last few kills are shown")
	expect_eq(get_label(feed.entries.get_child(0), "Victim").text, "Victim 2", "the oldest drop off the top")
	var entry := feed.entries.get_child(0) as Control
	feed.remove_entry(entry)
	expect_eq(feed.get_entry_count(), KillFeed.MAX_ENTRIES - 1, "a kill goes away when its time is up")
	feed.remove_entry(entry)
	expect_eq(feed.get_entry_count(), KillFeed.MAX_ENTRIES - 1, "and going away twice does nothing")
	await create_timer(KillFeed.SHOW_SECONDS + 0.5).timeout
	expect_eq(feed.get_entry_count(), 0, "after a few seconds every kill is gone")
	feed.queue_free()
