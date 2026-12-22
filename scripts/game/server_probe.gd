class_name ServerProbe
extends Node
## Measures a server's ping and asks how many players are on it, for the server list.
## Opens a short connection on the game port, separate from the game's own multiplayer: the time to
## connect is the ping, and the server sends its player count to every new peer (make_status). The
## connection never submits a name, so the server never makes a player of it.

signal updated

enum State { CHECKING, ONLINE, OFFLINE }

const REFRESH_SECONDS := 5.0
const CONNECT_TIMEOUT_SECONDS := 4.0
## An older server never sends its player count; then only the ping is known.
const STATUS_TIMEOUT_SECONDS := 1.5
## Marks the server's status among the other packets a new peer gets.
const STATUS_MARKER := "ABYSS_STATUS"

var address: String = ""
var port: int = 0
var state: State = State.CHECKING
var ping_msec: int = -1
## -1 until the server has told.
var player_count: int = -1
var max_players: int = -1

var active: bool = false
var peer: ENetMultiplayerPeer
var connected: bool = false
var phase_started_usec: int = 0
var next_check_msec: int = 0


func _process(_delta: float) -> void:
	if not active:
		return
	if peer == null:
		if Time.get_ticks_msec() >= next_check_msec:
			begin_check()
		return
	poll_check()


func _exit_tree() -> void:
	stop()


func start() -> void:
	if active:
		return
	active = true
	next_check_msec = 0


func stop() -> void:
	active = false
	close_connection()


func begin_check() -> void:
	connected = false
	phase_started_usec = Time.get_ticks_usec()
	peer = ENetMultiplayerPeer.new()
	if peer.create_client(address, port) != OK:
		finish_check(State.OFFLINE)


func poll_check() -> void:
	peer.poll()
	var status := peer.get_connection_status()
	var elapsed := (Time.get_ticks_usec() - phase_started_usec) / 1000000.0
	if not connected:
		if status == MultiplayerPeer.CONNECTION_CONNECTED:
			connected = true
			ping_msec = roundi(elapsed * 1000.0)
			phase_started_usec = Time.get_ticks_usec()
		elif status == MultiplayerPeer.CONNECTION_DISCONNECTED or elapsed > CONNECT_TIMEOUT_SECONDS:
			finish_check(State.OFFLINE)
		return
	while peer.get_available_packet_count() > 0:
		if read_status(peer.get_packet()):
			finish_check(State.ONLINE)
			return
	if status != MultiplayerPeer.CONNECTION_CONNECTED or elapsed > STATUS_TIMEOUT_SECONDS:
		player_count = -1
		max_players = -1
		finish_check(State.ONLINE)


func finish_check(new_state: State) -> void:
	close_connection()
	state = new_state
	if state == State.OFFLINE:
		ping_msec = -1
		player_count = -1
		max_players = -1
	next_check_msec = Time.get_ticks_msec() + int(REFRESH_SECONDS * 1000.0)
	updated.emit()


func close_connection() -> void:
	if peer != null:
		peer.close()
		peer = null


func get_text() -> String:
	match state:
		State.CHECKING:
			return "Checking…"
		State.OFFLINE:
			return "No answer"
	var players_text := "Players: ?" if player_count < 0 else "%d/%d players" % [player_count, max_players]
	return "%d ms\n%s" % [ping_msec, players_text]


## Takes the player count from a packet, if it is the server's status.
func read_status(packet: PackedByteArray) -> bool:
	# Godot puts one byte of its own in front of what SceneMultiplayer.send_bytes was given.
	var marker := STATUS_MARKER.to_ascii_buffer()
	if packet.size() <= marker.size() + 1 or packet.slice(1, marker.size() + 1) != marker:
		return false
	var data: Variant = JSON.parse_string(packet.slice(marker.size() + 1).get_string_from_utf8())
	if not data is Dictionary or not data.get("players") is float or not data.get("max") is float:
		return false
	player_count = maxi(int(data.players), 0)
	max_players = maxi(int(data.max), 0)
	return true


## Server: the bytes to send to a new peer.
static func make_status(players: int, limit: int) -> PackedByteArray:
	return (STATUS_MARKER + JSON.stringify({"players": players, "max": limit})).to_utf8_buffer()
