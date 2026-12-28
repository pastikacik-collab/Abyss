extends Node
## Owns transport setup and emits peer lifecycle events to the game scene.

signal peer_connected(peer_id: int)
signal peer_disconnected(peer_id: int)
signal connected_to_server
signal connection_failed(message: String)

const DEFAULT_PORT := 2456
const MAX_REMOTE_PEERS := 30
const DEFAULT_PLAYER_NAME := "Player"

var peer: ENetMultiplayerPeer
## Set before reloading the game scene to get the start screen, whatever the launch arguments say.
var skip_next_startup_connection := false
## Why the last match ended, for that start screen. Empty when the player left by choice.
var next_menu_message: String = ""
var player_name := DEFAULT_PLAYER_NAME


func _ready() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--name="):
			var requested_name := argument.trim_prefix("--name=").strip_edges()
			if not requested_name.is_empty():
				player_name = requested_name
				break
	multiplayer.peer_connected.connect(on_peer_connected)
	multiplayer.peer_disconnected.connect(on_peer_disconnected)
	multiplayer.connected_to_server.connect(on_connected_to_server)
	multiplayer.connection_failed.connect(on_connection_failed)
	multiplayer.server_disconnected.connect(on_server_disconnected)


## The address this client last joined, shown in the HUD once connected.
var server_address: String = ""


## The UDP port from a --port= launch argument, else DEFAULT_PORT.
func get_port_from_args() -> int:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--port="):
			return clampi(int(argument.trim_prefix("--port=")), 1, 65535)
	return DEFAULT_PORT


func start_from_args() -> Error:
	var address := ""
	var port := get_port_from_args()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--join="):
			address = argument.trim_prefix("--join=")
	if address.is_empty():
		return host(port)
	return join(address, port)


func host(port: int = DEFAULT_PORT) -> Error:
	close_peer()
	peer = ENetMultiplayerPeer.new()
	var error := peer.create_server(port, MAX_REMOTE_PEERS)
	if error != OK:
		peer = null
		var message := "Could not host on UDP port %d (error %d)." % [port, error]
		push_error(message)
		connection_failed.emit(message)
		return error
	multiplayer.multiplayer_peer = peer
	print("Dedicated server listening on UDP port %d." % port)
	return OK


func join(address: String, port: int = DEFAULT_PORT) -> Error:
	close_peer()
	peer = ENetMultiplayerPeer.new()
	var error := peer.create_client(address, port)
	if error != OK:
		peer = null
		var message := "Could not connect to %s:%d (error %d)." % [address, port, error]
		push_error(message)
		connection_failed.emit(message)
		return error
	multiplayer.multiplayer_peer = peer
	server_address = address
	print("Connecting to %s:%d…" % [address, port])
	return OK


func close_session() -> void:
	close_peer()


func is_server() -> bool:
	return multiplayer.has_multiplayer_peer() and multiplayer.is_server()


func disconnect_peer(peer_id: int) -> void:
	if is_server() and peer != null:
		peer.disconnect_peer(peer_id)


## Round-trip time to the server in milliseconds, or -1 when this is not a connected client.
func get_ping_msec() -> int:
	if peer == null or is_server():
		return -1
	if peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return -1
	var server_peer: ENetPacketPeer = peer.get_peer(1)
	if server_peer == null:
		return -1
	return int(server_peer.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME))


## Server: ping and packet loss of one client, for logs.
func describe_peer_connection(peer_id: int) -> String:
	if peer == null or not is_server() or not peer_id in multiplayer.get_peers():
		return "ping unknown"
	var client: ENetPacketPeer = peer.get_peer(peer_id)
	if client == null:
		return "ping unknown"
	return "ping %d ms, loss %.1f%%" % [
		int(client.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)),
		client.get_statistic(ENetPacketPeer.PEER_PACKET_LOSS) * 100.0 / ENetPacketPeer.PACKET_LOSS_SCALE,
	]


func close_peer() -> void:
	if multiplayer.has_multiplayer_peer():
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	peer = null


func on_peer_connected(peer_id: int) -> void:
	peer_connected.emit(peer_id)


func on_peer_disconnected(peer_id: int) -> void:
	peer_disconnected.emit(peer_id)


func on_connected_to_server() -> void:
	print("Connected to server. Local peer ID: %d" % multiplayer.get_unique_id())
	connected_to_server.emit()


func on_connection_failed() -> void:
	push_warning("Connection to the game server failed.")
	connection_failed.emit("Connection failed.")


func on_server_disconnected() -> void:
	push_warning("Disconnected from the game server.")
	connection_failed.emit("Server disconnected.")
