extends Node
## Manages local ENet hosting/joining, lobby UI state, and player spawning/despawning.

const DEFAULT_ADDRESS: String = "127.0.0.1"
const DEFAULT_PORT: int = 8910
const MAX_CLIENTS: int = 4

@export var player_scene: PackedScene = preload("res://scenes/player/Player.tscn")

@onready var lobby_ui: CanvasLayer = $LobbyUI
@onready var host_button: Button = $LobbyUI/CenterContainer/PanelContainer/MarginContainer/VBoxContainer/HostButton
@onready var join_button: Button = $LobbyUI/CenterContainer/PanelContainer/MarginContainer/VBoxContainer/JoinButton
@onready var status_label: Label = $LobbyUI/CenterContainer/PanelContainer/MarginContainer/VBoxContainer/StatusLabel
@onready var players_container: Node3D = $Players
@onready var spawn_point: Marker3D = $SubTest/SpawnPoint


func _ready() -> void:
	host_button.pressed.connect(_on_host_pressed)
	join_button.pressed.connect(_on_join_pressed)

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _on_host_pressed() -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(DEFAULT_PORT, MAX_CLIENTS)
	if err != OK:
		status_label.text = "Failed to host on port %d (error %d)." % [DEFAULT_PORT, err]
		return

	multiplayer.multiplayer_peer = peer
	lobby_ui.hide()
	print("[Network] Hosting server on port %d" % DEFAULT_PORT)

	# Spawn the host's own player character (peer ID 1).
	_spawn_player(multiplayer.get_unique_id())


func _on_join_pressed() -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(DEFAULT_ADDRESS, DEFAULT_PORT)
	if err != OK:
		status_label.text = "Failed to connect to %s:%d (error %d)." % [DEFAULT_ADDRESS, DEFAULT_PORT, err]
		return

	multiplayer.multiplayer_peer = peer
	_set_buttons_disabled(true)
	status_label.text = "Connecting to %s:%d..." % [DEFAULT_ADDRESS, DEFAULT_PORT]
	print("[Network] Connecting to %s:%d" % [DEFAULT_ADDRESS, DEFAULT_PORT])


func _on_peer_connected(peer_id: int) -> void:
	print("[Network] Peer connected: %d" % peer_id)
	if not multiplayer.is_server():
		return

	_spawn_player(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	print("[Network] Peer disconnected: %d" % peer_id)
	if not multiplayer.is_server():
		return

	var player_node := players_container.get_node_or_null(str(peer_id))
	if player_node:
		player_node.queue_free()


func _on_connected_to_server() -> void:
	print("[Network] Connected to server as peer %d" % multiplayer.get_unique_id())
	lobby_ui.hide()
	status_label.text = ""
	_set_buttons_disabled(false)


func _on_connection_failed() -> void:
	print("[Network] Connection failed.")
	_reset_to_lobby("Connection failed. Is a host running?")


func _on_server_disconnected() -> void:
	print("[Network] Server disconnected.")
	_reset_to_lobby("Disconnected from host.")


func _spawn_player(peer_id: int) -> void:
	if players_container.has_node(str(peer_id)):
		return

	var player := player_scene.instantiate() as Node3D
	player.name = str(peer_id)

	# Offset each player slightly from the spawn point so they don't overlap.
	var base_pos: Vector3 = spawn_point.global_position if spawn_point else Vector3.ZERO
	var offset_x: float = (players_container.get_child_count() % 4) * 1.5 - 1.5
	player.position = base_pos + Vector3(offset_x, 0.0, 0.0)

	# Adding to the MultiplayerSpawner's spawn_path replicates the player to all peers.
	players_container.add_child(player, true)


func _reset_to_lobby(message: String) -> void:
	multiplayer.multiplayer_peer = null
	for child in players_container.get_children():
		child.queue_free()

	_set_buttons_disabled(false)
	status_label.text = message
	lobby_ui.show()


func _set_buttons_disabled(disabled: bool) -> void:
	host_button.disabled = disabled
	join_button.disabled = disabled
