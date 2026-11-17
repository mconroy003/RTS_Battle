extends Node
## Autoload "Net": lobby, roster and transport. The host is the server (peer id 1) and runs
## the only real Simulation; clients send it commands and receive snapshots.
## Offline single-player uses the same roster, just without a network peer.

signal roster_changed
signal join_failed(reason: String)
signal disconnected(reason: String)
signal command_received(cmd: Dictionary)  # host only
signal snapshot_received(chunk: PackedByteArray)  # clients only

const DEFAULT_PORT := 7777
const GAME_SCENE := "res://scenes/main.tscn"
const MENU_SCENE := "res://scenes/menu.tscn"

enum Mode { OFFLINE, HOST, CLIENT }

var mode := Mode.OFFLINE
## slot -> {"slot": int, "name": String, "alliance": int, "peer": int (0 = AI), "ai": bool}
var roster := {}
var my_slot := 0
var in_game := false
## The map for the next game: empty = the built-in world, otherwise a painted map's data.
## The host picks it; clients learn its name in the lobby and get the full data at start.
var map_data := {}
## Game rules chosen in the lobby (see Simulation.DEFAULT_OPTIONS).
var options := Simulation.DEFAULT_OPTIONS.duplicate()
signal options_changed
var map_name := MapDef.BUILTIN_NAME
signal map_changed


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func() -> void: _fail("Couldn't reach the host."))
	multiplayer.server_disconnected.connect(func() -> void: _fail("The host left the game."))


# ---------------------------------------------------------------- lobby setup

func start_offline(player_name: String, ai_count := 1) -> void:
	leave()
	roster = {}
	_add(0, player_name, 0, false)
	for i in ai_count:
		var slot := _free_slot()
		_add(slot, "Computer", slot, true)
	my_slot = 0


func host(port: int, player_name: String) -> Error:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MapDef.MAX_PLAYERS - 1)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	mode = Mode.HOST
	roster = {}
	_add(0, player_name, 0, false)
	my_slot = 0
	roster_changed.emit()
	return OK


func join(address: String, port: int, player_name: String) -> Error:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	set_meta("pending_name", player_name)
	return OK


func leave() -> void:
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	mode = Mode.OFFLINE
	roster = {}
	in_game = false


func is_host() -> bool:
	return mode != Mode.CLIENT


## Seat order (lowest slot first). Seat decides which start territory you get.
func seats() -> Array:
	var s := roster.keys()
	s.sort()
	return s


func sim_roster() -> Array:
	return seats().map(func(slot: int) -> Dictionary: return {"slot": slot, "alliance": roster[slot].alliance})


func add_ai() -> void:
	if mode == Mode.CLIENT or roster.size() >= MapDef.max_players(map_data):
		return
	var slot := _free_slot()
	_add(slot, "Computer", slot, true)
	_broadcast_roster()


func remove_player(slot: int) -> void:
	if mode == Mode.CLIENT or slot == my_slot or not roster.has(slot):
		return
	var peer: int = roster[slot].peer
	roster.erase(slot)
	if peer > 0:
		_kicked.rpc_id(peer)
	_broadcast_roster()


## Change a slot's alliance. Clients may only change their own.
func set_alliance(slot: int, alliance_id: int) -> void:
	if mode == Mode.CLIENT:
		_request_alliance.rpc_id(1, alliance_id)
	elif roster.has(slot):
		roster[slot].alliance = alliance_id
		_broadcast_roster()


## Host/offline: choose the map for the next game (empty data = the built-in world).
func set_map(data: Dictionary) -> void:
	if mode == Mode.CLIENT:
		return
	map_data = data
	map_name = str(data.get("name", MapDef.BUILTIN_NAME)) if not data.is_empty() else MapDef.BUILTIN_NAME
	map_changed.emit()
	if mode == Mode.HOST:
		_sync_map.rpc(map_name, MapDef.max_players(map_data))


func start_game() -> void:
	if mode == Mode.CLIENT or roster.size() < 2 or roster.size() > MapDef.max_players(map_data):
		return
	if mode == Mode.HOST:
		_begin.rpc(map_data, options)
	else:
		_begin(map_data, options)


# ---------------------------------------------------------------- in game

## Client: send a command to the host.
func send_command(cmd: Dictionary) -> void:
	_command.rpc_id(1, cmd)


## Host: send the latest state to every client, one packet per chunk.
func broadcast_snapshot(chunks: Array[PackedByteArray]) -> void:
	if mode == Mode.HOST and multiplayer.get_peers().size() > 0:
		for chunk in chunks:
			_snapshot.rpc(chunk)


func back_to_menu() -> void:
	leave()
	get_tree().change_scene_to_file(MENU_SCENE)


# ---------------------------------------------------------------- RPCs

@rpc("any_peer", "reliable")
func _register(player_name: String) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if mode != Mode.HOST:
		return
	if in_game:
		_rejected.rpc_id(peer, "That game has already started.")
	elif roster.size() >= MapDef.max_players(map_data):
		_rejected.rpc_id(peer, "That game is full.")
	else:
		var slot := _free_slot()
		_add(slot, player_name.left(20), slot, false, peer)
		_broadcast_roster()


@rpc("authority", "reliable")
func _rejected(reason: String) -> void:
	_fail(reason)


@rpc("authority", "reliable")
func _kicked() -> void:
	_fail("The host removed you from the lobby.")


@rpc("authority", "reliable")
func _sync_roster(new_roster: Dictionary) -> void:
	roster = new_roster
	for slot in roster:
		if roster[slot].peer == multiplayer.get_unique_id():
			my_slot = slot
	roster_changed.emit()


@rpc("any_peer", "reliable")
func _request_alliance(alliance_id: int) -> void:
	var slot := _slot_of_peer(multiplayer.get_remote_sender_id())
	if mode == Mode.HOST and slot >= 0 and not in_game:
		roster[slot].alliance = clampi(alliance_id, 0, MapDef.MAX_PLAYERS - 1)
		_broadcast_roster()


@rpc("authority", "reliable")
func _sync_map(new_name: String, _players: int) -> void:
	map_name = new_name
	map_changed.emit()


## Host/offline: change a game rule for the next game.
func set_option(key: String, value: Variant) -> void:
	if mode == Mode.CLIENT or not Simulation.DEFAULT_OPTIONS.has(key):
		return
	options[key] = value
	options_changed.emit()
	if mode == Mode.HOST:
		_sync_options.rpc(options)


@rpc("authority", "reliable")
func _sync_options(new_options: Dictionary) -> void:
	options = new_options
	options_changed.emit()


@rpc("authority", "call_local", "reliable")
func _begin(data: Dictionary, game_options: Dictionary) -> void:
	map_data = data
	options = game_options
	in_game = true
	get_tree().change_scene_to_file(GAME_SCENE)


@rpc("any_peer", "reliable")
func _command(cmd: Dictionary) -> void:
	if mode != Mode.HOST:
		return
	var slot := _slot_of_peer(multiplayer.get_remote_sender_id())
	if slot < 0:
		return
	cmd["player"] = slot  # never trust the sender's claim
	command_received.emit(cmd)


@rpc("authority", "unreliable_ordered", "call_remote", 1)
func _snapshot(chunk: PackedByteArray) -> void:
	snapshot_received.emit(chunk)


# ---------------------------------------------------------------- internals

func _on_connected() -> void:
	_register.rpc_id(1, str(get_meta("pending_name", "Player")))


func _on_peer_connected(_peer: int) -> void:
	pass  # players are added once they register their name


func _on_peer_disconnected(peer: int) -> void:
	if mode != Mode.HOST:
		return
	var slot := _slot_of_peer(peer)
	if slot < 0:
		return
	if in_game:
		# Keep their army in the fight: the computer takes over the seat.
		roster[slot].ai = true
		roster[slot].peer = 0
		roster[slot].name += " (left)"
	else:
		roster.erase(slot)
	_broadcast_roster()


func _broadcast_roster() -> void:
	roster_changed.emit()
	if mode == Mode.HOST:
		_sync_roster.rpc(roster)
		_sync_map.rpc(map_name, MapDef.max_players(map_data))
		_sync_options.rpc(options)


func _add(slot: int, player_name: String, alliance_id: int, ai: bool, peer := 1) -> void:
	roster[slot] = {"slot": slot, "name": player_name, "alliance": alliance_id, "peer": 0 if ai else peer, "ai": ai, "level": "normal"}


## Host/offline: how well a computer player plays ("easy", "normal", "hard").
func set_ai_level(slot: int, level: String) -> void:
	if mode == Mode.CLIENT or not roster.has(slot) or not roster[slot].ai or not AiPlayer.LEVELS.has(level):
		return
	roster[slot].level = level
	_broadcast_roster()


func _free_slot() -> int:
	for i in MapDef.MAX_PLAYERS:
		if not roster.has(i):
			return i
	return -1


func _slot_of_peer(peer: int) -> int:
	for slot in roster:
		if roster[slot].peer == peer:
			return slot
	return -1


func _fail(reason: String) -> void:
	var was_in_game := in_game
	leave()
	if was_in_game:
		disconnected.emit(reason)
	else:
		join_failed.emit(reason)
