extends Node
## Server-authoritative hull integrity and leak spawning manager.
## Syncs hull HP, active leaks, and game over / restart state to all connected peers.

@export var hull_leak_scene: PackedScene = preload("res://scenes/stations/HullLeak.tscn")
@export var max_active_leaks: int = 3
@export var drain_per_leak_per_sec: float = 2.0
@export var leak_spawn_interval: float = 15.0
@export var sync_interval: float = 0.25

@onready var leak_slots_container: Node3D = $"../LeakSlots"
@onready var active_leaks_container: Node3D = $"../ActiveLeaks"
@onready var hull_hud: CanvasLayer = $"../HullHUD"
@onready var hull_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/HullLabel"
@onready var leaks_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/LeaksLabel"
@onready var game_over_panel: CenterContainer = $"../HullHUD/GameOverCenter"
@onready var restart_button: Button = $"../HullHUD/GameOverCenter/PanelContainer/MarginContainer/VBoxContainer/RestartButton"
@onready var restart_hint_label: Label = $"../HullHUD/GameOverCenter/PanelContainer/MarginContainer/VBoxContainer/RestartHintLabel"
@onready var repair_hint_panel: PanelContainer = $"../HullHUD/BottomHintCenter/RepairHintPanel"
@onready var repair_hint_label: Label = $"../HullHUD/BottomHintCenter/RepairHintPanel/MarginContainer/RepairHintLabel"

var hull_integrity: float = 100.0
var is_game_over: bool = false

var _session_running: bool = false
var _spawn_timer: float = 0.0
var _sync_timer: float = 0.0
var _leak_slots: Array[Marker3D] = []


func _ready() -> void:
	add_to_group("hull_manager")
	if leak_slots_container:
		for child in leak_slots_container.get_children():
			if child is Marker3D:
				_leak_slots.append(child)

	if restart_button:
		restart_button.pressed.connect(_on_restart_pressed)

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	if hull_hud:
		hull_hud.hide()
	if game_over_panel:
		game_over_panel.hide()
	if repair_hint_panel:
		repair_hint_panel.hide()
	_update_hud()


func _process(delta: float) -> void:
	var active_peer := _has_active_network_session()

	# Detect when the host starts a server (since connected_to_server only fires on clients).
	if active_peer and multiplayer.is_server() and not _session_running:
		_start_host_session()
	elif not active_peer and _session_running:
		_stop_session()
		return

	if not _session_running:
		return

	_update_repair_hint()

	if not multiplayer.is_server() or is_game_over:
		return

	var leak_count: int = active_leaks_container.get_child_count()

	# Drain hull integrity proportional to active leaks.
	if leak_count > 0:
		hull_integrity = maxf(0.0, hull_integrity - float(leak_count) * drain_per_leak_per_sec * delta)
		if hull_integrity <= 0.0:
			is_game_over = true
			print("[HullManager] HULL BREACHED / GAME OVER!")
			_sync_hull_state.rpc(0.0, true)
			return

	# Periodically sync hull HP to clients.
	_sync_timer += delta
	if _sync_timer >= sync_interval:
		_sync_timer = 0.0
		_sync_hull_state.rpc(hull_integrity, is_game_over)

	# Periodically spawn a new leak at an available slot up to max_active_leaks.
	_spawn_timer += delta
	if _spawn_timer >= leak_spawn_interval:
		_spawn_timer = 0.0
		if leak_count < max_active_leaks:
			_try_spawn_random_leak()


func _has_active_network_session() -> bool:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer is OfflineMultiplayerPeer:
		return false
	return peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _start_host_session() -> void:
	_session_running = true
	if hull_hud:
		hull_hud.show()
	_reset_state_local()
	# Spawn the initial test leak at slot 0 (near the central bulkhead).
	if _leak_slots.size() > 0:
		_spawn_leak_rpc.rpc(0, 0.0, 0)
	_sync_hull_state.rpc(hull_integrity, is_game_over)


func _stop_session() -> void:
	_session_running = false
	_reset_state_local()
	if hull_hud:
		hull_hud.hide()


func _on_connected_to_server() -> void:
	_session_running = true
	if hull_hud:
		hull_hud.show()
	_update_hud()


func _on_server_disconnected() -> void:
	_stop_session()


func _on_peer_connected(peer_id: int) -> void:
	if not multiplayer.is_server() or not _session_running:
		return

	# Sync current hull state and all active leaks to the newly joined client.
	_sync_hull_state.rpc_id(peer_id, hull_integrity, is_game_over)
	for child in active_leaks_container.get_children():
		var leak := child as HullLeak
		if leak:
			_spawn_leak_rpc.rpc_id(peer_id, leak.slot_index, leak.repair_progress, leak.active_repairer_peer_id)


func _on_restart_pressed() -> void:
	if not multiplayer.is_server():
		return

	print("[HullManager] Host restarting hull session...")
	_reset_hull_rpc.rpc()
	_reset_players_and_stations()
	if _leak_slots.size() > 0:
		_spawn_leak_rpc.rpc(0, 0.0, 0)
	_sync_hull_state.rpc(hull_integrity, is_game_over)


func _reset_players_and_stations() -> void:
	var scene_root := get_tree().current_scene
	if not scene_root:
		return

	# Reset all connected players' positions, carried items, and control locks.
	var players_container := scene_root.get_node_or_null("Players")
	var spawn_point := get_parent().get_node_or_null("SpawnPoint") as Marker3D
	var base_pos: Vector3 = spawn_point.global_position if spawn_point else Vector3.ZERO

	if players_container:
		var idx: int = 0
		for child in players_container.get_children():
			if child.has_method("reset_for_restart_rpc"):
				var offset_x: float = (idx % 4) * 1.5 - 1.5
				var target_pos: Vector3 = base_pos + Vector3(offset_x, 0.0, 0.0)
				child.reset_for_restart_rpc.rpc(target_pos)
			idx += 1

	# Reset stations that hold match state (e.g., loaded torpedo tube).
	for node in get_tree().get_nodes_in_group("interactable_stations"):
		if node.has_method("reset_station_on_server"):
			node.reset_station_on_server()


func _try_spawn_random_leak() -> void:
	var free_indices: Array[int] = []
	for i in range(_leak_slots.size()):
		if not active_leaks_container.has_node(_leak_node_name(i)):
			free_indices.append(i)

	if free_indices.is_empty():
		return

	var chosen_slot: int = free_indices[randi() % free_indices.size()]
	_spawn_leak_rpc.rpc(chosen_slot, 0.0, 0)


func _on_leak_repaired(leak: HullLeak) -> void:
	if not multiplayer.is_server():
		return

	var slot_idx: int = leak.slot_index
	print("[HullManager] Leak at slot %d fully repaired!" % slot_idx)
	_remove_leak_rpc.rpc(slot_idx)
	_sync_hull_state.rpc(hull_integrity, is_game_over)


@rpc("authority", "call_local", "reliable")
func _spawn_leak_rpc(slot_index: int, initial_progress: float, repairer_peer_id: int = 0) -> void:
	if slot_index < 0 or slot_index >= _leak_slots.size():
		return
	if not hull_leak_scene or not active_leaks_container:
		return

	var node_name := _leak_node_name(slot_index)
	if active_leaks_container.has_node(node_name):
		return

	var leak := hull_leak_scene.instantiate() as HullLeak
	if not leak:
		return

	leak.name = node_name
	active_leaks_container.add_child(leak)
	leak.global_position = _leak_slots[slot_index].global_position
	leak.setup_leak(slot_index, initial_progress, repairer_peer_id)

	if multiplayer.is_server():
		leak.repaired.connect(_on_leak_repaired)

	_update_hud()


@rpc("authority", "call_local", "reliable")
func _remove_leak_rpc(slot_index: int) -> void:
	if not active_leaks_container:
		return

	var leak := active_leaks_container.get_node_or_null(_leak_node_name(slot_index))
	if leak:
		active_leaks_container.remove_child(leak)
		leak.queue_free()

	_update_hud()


@rpc("authority", "call_local", "reliable")
func _sync_hull_state(hp: float, game_over: bool) -> void:
	hull_integrity = clampf(hp, 0.0, 100.0)
	is_game_over = game_over
	_set_all_players_locked(is_game_over)
	_update_hud()


func _set_all_players_locked(locked: bool) -> void:
	var scene_root := get_tree().current_scene
	if not scene_root:
		return

	var players_container := scene_root.get_node_or_null("Players")
	if not players_container:
		return

	for child in players_container.get_children():
		if child.has_method("set_input_locked"):
			child.set_input_locked(locked)


@rpc("authority", "call_local", "reliable")
func _reset_hull_rpc() -> void:
	_reset_state_local()


func _reset_state_local() -> void:
	hull_integrity = 100.0
	is_game_over = false
	_spawn_timer = 0.0
	_sync_timer = 0.0

	if active_leaks_container:
		for child in active_leaks_container.get_children():
			active_leaks_container.remove_child(child)
			child.queue_free()

	_update_hud()


func _update_hud() -> void:
	var leak_count: int = active_leaks_container.get_child_count() if active_leaks_container else 0
	var hp_int: int = int(ceil(hull_integrity))

	if hull_label:
		hull_label.text = "Hull: %d%%" % hp_int
		if hull_integrity > 60.0:
			hull_label.modulate = Color(0.4, 0.95, 0.45, 1)
		elif hull_integrity > 30.0:
			hull_label.modulate = Color(0.98, 0.82, 0.25, 1)
		else:
			hull_label.modulate = Color(1.0, 0.3, 0.25, 1)

	if leaks_label:
		leaks_label.text = "Active Leaks: %d" % leak_count
		leaks_label.modulate = Color(1.0, 0.45, 0.35, 1) if leak_count > 0 else Color(0.8, 0.9, 0.95, 1)

	if game_over_panel:
		game_over_panel.visible = is_game_over
		if is_game_over:
			var is_host: bool = _has_active_network_session() and multiplayer.is_server()
			if restart_button:
				restart_button.visible = is_host
			if restart_hint_label:
				restart_hint_label.visible = not is_host


func _update_repair_hint() -> void:
	if not repair_hint_panel or not repair_hint_label:
		return

	if is_game_over or not active_leaks_container:
		repair_hint_panel.hide()
		return

	var local_player := _find_local_player()
	if not is_instance_valid(local_player):
		repair_hint_panel.hide()
		return

	var near_leak: HullLeak = null
	for child in active_leaks_container.get_children():
		var leak := child as HullLeak
		if leak and leak.is_player_in_range(local_player):
			near_leak = leak
			break

	if near_leak:
		repair_hint_panel.show()
		if local_player.has_method("is_repairing") and local_player.is_repairing():
			repair_hint_label.text = "Repairing leak... (release E to stop)"
		else:
			repair_hint_label.text = "Hold [E] to repair leak"
	else:
		repair_hint_panel.hide()


func _find_local_player() -> Node3D:
	var scene_root := get_tree().current_scene
	if not scene_root:
		return null

	var players_container := scene_root.get_node_or_null("Players")
	if not players_container:
		return null

	return players_container.get_node_or_null(str(multiplayer.get_unique_id())) as Node3D


func _leak_node_name(slot_index: int) -> String:
	return "Leak_%d" % slot_index
