extends Node
# Run Speed - networking (host / join / dedicated server). Autoload name: Net
#
# Dedicated server:  RunSpeedServer.x86_64 --headless -- --server [--port=7777]

const DEFAULT_PORT := 7777
const MAX_PLAYERS := 16
# Put your public server address here before exporting (IP or domain):
const PUBLIC_SERVER := "YOUR_SERVER_IP"

signal players_changed
signal player_left(id: int)
signal connect_failed
signal server_lost

var port := DEFAULT_PORT
var player_name := "Player"
var players := {}  # peer id -> name
var in_game := false
var dedicated := false
var bot_count := 3
const BOT_NAMES := ["Bot Ali", "Bot Omar", "Bot Sara", "Bot Zaid", "Bot Mona", "Bot Khaled", "Bot Huda", "Bot Fares"]


func _ready() -> void:
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connect_failed)
	multiplayer.server_disconnected.connect(_on_server_lost)

	var args := OS.get_cmdline_args() + OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--port="):
			port = int(a.get_slice("=", 1))
		if a.begins_with("--bots="):
			bot_count = int(a.get_slice("=", 1))
	if "--server" in args:
		call_deferred("_start_dedicated")


func _start_dedicated() -> void:
	var peer := ENetMultiplayerPeer.new()
	if peer.create_server(port, MAX_PLAYERS) != OK:
		push_error("Run Speed server: could not open UDP port %d" % port)
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = peer
	dedicated = true
	players = {}
	print("Run Speed dedicated server running on UDP port %d" % port)
	start_game()


func host_game(pname: String) -> bool:
	player_name = pname
	var peer := ENetMultiplayerPeer.new()
	if peer.create_server(port, MAX_PLAYERS - 1) != OK:
		return false
	multiplayer.multiplayer_peer = peer
	players = {1: player_name}
	players_changed.emit()
	return true


func join_game(pname: String, ip: String) -> bool:
	player_name = pname
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client(ip, port) != OK:
		return false
	multiplayer.multiplayer_peer = peer
	return true


func leave() -> void:
	var peer := multiplayer.multiplayer_peer
	if peer != null:
		peer.close()
	multiplayer.multiplayer_peer = null
	players.clear()
	in_game = false


func start_game() -> void:
	if multiplayer.is_server():
		for i in clampi(bot_count, 0, BOT_NAMES.size()):
			players[-(i + 1)] = BOT_NAMES[i]
		sync_players.rpc(players)
		_begin.rpc()


@rpc("authority", "call_local", "reliable")
func _begin() -> void:
	in_game = true
	get_tree().change_scene_to_file("res://game.tscn")


func _on_connected() -> void:
	register_player.rpc_id(1, player_name)


@rpc("any_peer", "reliable")
func register_player(pname: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	players[id] = pname
	sync_players.rpc(players)
	if in_game:
		_begin.rpc_id(id)  # late joiners go straight into the city


@rpc("authority", "call_local", "reliable")
func sync_players(d: Dictionary) -> void:
	players = d
	players_changed.emit()


func _on_peer_disconnected(id: int) -> void:
	players.erase(id)
	if multiplayer.is_server():
		sync_players.rpc(players)
	player_left.emit(id)


func _on_connect_failed() -> void:
	leave()
	connect_failed.emit()


func _on_server_lost() -> void:
	leave()
	server_lost.emit()
