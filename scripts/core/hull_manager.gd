extends Node
## Server-authoritative hull integrity, scaled leak drain, and bilge pump manager.
## Syncs hull HP, active leaks, bilge pump state, and game over / restart to all peers.

@export var hull_leak_scene: PackedScene = preload("res://scenes/stations/HullLeak.tscn")
@export var max_active_leaks: int = 3
@export var base_drain_per_leak: float = 0.75
@export var multi_leak_escalation: float = 0.25
@export var max_leak_drain_per_sec: float = 6.0
@export var leak_spawn_interval: float = 15.0
@export var sync_interval: float = 0.25

@export_group("Bilge Pump")
@export var pump_duration: float = 6.0
@export var pump_cooldown: float = 10.0
@export var pump_drain_reduction: float = 1.5
@export var pump_recovery_rate: float = 0.8
@export var pump_recovery_cap: float = 90.0
@export var water_fill_per_leak: float = 0.032
@export var pump_water_drain_rate: float = 0.14

@onready var leak_slots_container: Node3D = $"../LeakSlots"
@onready var active_leaks_container: Node3D = $"../ActiveLeaks"
@onready var hull_hud: CanvasLayer = $"../HullHUD"
@onready var hull_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/HullLabel"
@onready var leaks_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/LeaksLabel"
@onready var drain_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/DrainLabel"
@onready var pump_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/PumpLabel"
@onready var game_over_panel: CenterContainer = $"../HullHUD/GameOverCenter"
@onready var restart_button: Button = $"../HullHUD/GameOverCenter/PanelContainer/MarginContainer/VBoxContainer/RestartButton"
@onready var restart_hint_label: Label = $"../HullHUD/GameOverCenter/PanelContainer/MarginContainer/VBoxContainer/RestartHintLabel"
@onready var repair_hint_panel: PanelContainer = $"../HullHUD/BottomHintCenter/RepairHintPanel"
@onready var repair_hint_label: Label = $"../HullHUD/BottomHintCenter/RepairHintPanel/MarginContainer/RepairHintLabel"

var hull_integrity: float = 100.0
var is_game_over: bool = false
var encounter_active: bool = false

var pump_active: bool = false
var pump_time_remaining: float = 0.0
var pump_cooldown_remaining: float = 0.0
var current_net_drain: float = 0.0
var water_level: float = 0.0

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

	if not multiplayer.is_server() or is_game_over or not encounter_active:
		return

	# Tick bilge pump active duration / cooldown on the server.
	var pump_state_changed: bool = false
	if pump_active:
		pump_time_remaining = maxf(0.0, pump_time_remaining - delta)
		if pump_time_remaining <= 0.0:
			pump_active = false
			pump_cooldown_remaining = _get_effective_pump_cooldown()
			pump_state_changed = true
			print("[HullManager] Bilge pump finished -> cooldown %.0fs" % pump_cooldown_remaining)
	elif pump_cooldown_remaining > 0.0:
		pump_cooldown_remaining = maxf(0.0, pump_cooldown_remaining - delta)
		if pump_cooldown_remaining <= 0.0:
			pump_state_changed = true

	var leak_count: int = active_leaks_container.get_child_count()
	var raw_drain: float = calculate_leak_drain(leak_count)

	# Apply scaled leak drain, mitigated or slightly reversed (below cap) while bilge pump is active.
	if pump_active:
		if raw_drain > pump_drain_reduction:
			current_net_drain = raw_drain - pump_drain_reduction
			hull_integrity = maxf(0.0, hull_integrity - current_net_drain * delta)
		else:
			if hull_integrity < pump_recovery_cap:
				current_net_drain = -pump_recovery_rate
				hull_integrity = minf(pump_recovery_cap, hull_integrity + pump_recovery_rate * delta)
			else:
				current_net_drain = 0.0
	else:
		current_net_drain = raw_drain
		if current_net_drain > 0.0:
			hull_integrity = maxf(0.0, hull_integrity - current_net_drain * delta)

	# Authoritative interior floodwater level (rises with leaks/damage, drains briskly when pumping).
	var min_damage_water: float = clampf((100.0 - hull_integrity) / 100.0 * 0.85, 0.0, 0.95)
	if pump_active:
		water_level = maxf(0.0, water_level - pump_water_drain_rate * delta)
	elif leak_count > 0:
		var leak_fill: float = float(leak_count) * water_fill_per_leak * _get_drain_multiplier()
		water_level = clampf(maxf(water_level + leak_fill * delta, min_damage_water), 0.0, 1.0)
	else:
		water_level = move_toward(water_level, min_damage_water, 0.04 * delta)

	if hull_integrity <= 0.0:
		is_game_over = true
		pump_active = false
		pump_time_remaining = 0.0
		current_net_drain = 0.0
		water_level = 1.0
		print("[HullManager] HULL BREACHED / GAME OVER!")
		_sync_water_level.rpc(water_level)
		_sync_pump_state.rpc(false, 0.0, pump_cooldown_remaining, 0.0)
		_sync_hull_state.rpc(0.0, true)
		return

	# Sync hull HP, water level, and pump state periodically (or immediately on pump phase transition).
	_sync_timer += delta
	if pump_state_changed or _sync_timer >= sync_interval:
		_sync_timer = 0.0
		_sync_water_level.rpc(water_level)
		_sync_pump_state.rpc(pump_active, pump_time_remaining, pump_cooldown_remaining, current_net_drain)
		_sync_hull_state.rpc(hull_integrity, is_game_over)

	# Periodically spawn a new leak at an available slot up to max_active_leaks.
	_spawn_timer += delta
	if _spawn_timer >= leak_spawn_interval:
		_spawn_timer = 0.0
		if leak_count < max_active_leaks:
			_try_spawn_random_leak()


## Calculates total hull drain per second: linear base + escalation for 2+ leaks, clamped to max.
func calculate_leak_drain(leak_count: int) -> float:
	if leak_count <= 0:
		return 0.0
	var escalation: float = 1.0 + float(maxi(0, leak_count - 1)) * multi_leak_escalation
	var raw: float = minf(max_leak_drain_per_sec, float(leak_count) * base_drain_per_leak * escalation)
	return raw * _get_drain_multiplier()


## Server-side entry point called by BilgePump station when a player presses E.
func try_activate_pump(player_name: String) -> bool:
	if not multiplayer.is_server() or is_game_over or not encounter_active:
		return false
	if pump_active or pump_cooldown_remaining > 0.0:
		return false

	pump_active = true
	pump_time_remaining = _get_effective_pump_duration()
	print("[HullManager] Player %s activated bilge pump (%.0fs)" % [player_name, pump_time_remaining])
	_sync_pump_state.rpc(pump_active, pump_time_remaining, pump_cooldown_remaining, current_net_drain)
	return true


## Called by RunManager when starting a new sector encounter.
func start_encounter(spawn_interval: float) -> void:
	if not multiplayer.is_server():
		return

	encounter_active = true
	leak_spawn_interval = spawn_interval
	_spawn_timer = 0.0
	_sync_timer = 0.0
	if _leak_slots.size() > 0:
		_spawn_leak_rpc.rpc(0, 0.0, 0)
	current_net_drain = calculate_leak_drain(active_leaks_container.get_child_count())
	_sync_pump_state.rpc(pump_active, pump_time_remaining, pump_cooldown_remaining, current_net_drain)
	_sync_hull_state.rpc(hull_integrity, is_game_over)


## Called by RunManager when a sector encounter is cleared.
func end_encounter_clear_leaks() -> void:
	if not multiplayer.is_server():
		return

	encounter_active = false
	pump_active = false
	pump_time_remaining = 0.0
	current_net_drain = 0.0
	_spawn_timer = 0.0

	var slots_to_remove: Array[int] = []
	for child in active_leaks_container.get_children():
		var leak := child as HullLeak
		if leak:
			slots_to_remove.append(leak.slot_index)
	for slot_idx in slots_to_remove:
		_remove_leak_rpc.rpc(slot_idx)

	water_level = minf(water_level, clampf((100.0 - hull_integrity) / 100.0 * 0.5, 0.0, 0.5))
	_sync_water_level.rpc(water_level)
	_sync_pump_state.rpc(pump_active, pump_time_remaining, pump_cooldown_remaining, 0.0)
	_sync_hull_state.rpc(hull_integrity, is_game_over)


## Heals hull integrity on the server (e.g., Repair Dock), capped at 100%.
func heal_hull_on_server(amount: float) -> void:
	if not multiplayer.is_server():
		return

	hull_integrity = minf(100.0, hull_integrity + amount)
	water_level = maxf(0.0, water_level - amount / 100.0)
	_sync_water_level.rpc(water_level)
	_sync_hull_state.rpc(hull_integrity, is_game_over)


## Returns seconds until the next leak spawn during an active encounter.
func get_next_leak_countdown() -> float:
	if not encounter_active:
		return 0.0
	return maxf(0.0, leak_spawn_interval - _spawn_timer)


## Public wrapper so Victory overlay can reuse the exact same host restart flow.
func request_host_restart() -> void:
	_on_restart_pressed()


## Re-evaluates player movement locks based on both Game Over and RunManager overlay phases.
func refresh_player_locks() -> void:
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	var overlay_lock: bool = run_mgr != null and run_mgr.has_method("should_lock_players") and run_mgr.should_lock_players()
	_set_all_players_locked(is_game_over or overlay_lock)


func _get_drain_multiplier() -> float:
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	if run_mgr and run_mgr.has_method("get_drain_multiplier"):
		return float(run_mgr.get_drain_multiplier())
	return 1.0


func _get_effective_pump_duration() -> float:
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	var bonus: float = float(run_mgr.get_pump_duration_bonus()) if run_mgr and run_mgr.has_method("get_pump_duration_bonus") else 0.0
	return pump_duration + bonus


func _get_effective_pump_cooldown() -> float:
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	var reduction: float = float(run_mgr.get_pump_cooldown_reduction()) if run_mgr and run_mgr.has_method("get_pump_cooldown_reduction") else 0.0
	return maxf(2.0, pump_cooldown - reduction)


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
	# If RunManager is present, stay in PORT until host selects a route node.
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	if not run_mgr and _leak_slots.size() > 0:
		encounter_active = true
		_spawn_leak_rpc.rpc(0, 0.0, 0)
	current_net_drain = calculate_leak_drain(active_leaks_container.get_child_count())
	_sync_pump_state.rpc(pump_active, pump_time_remaining, pump_cooldown_remaining, current_net_drain)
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

	# Sync current hull state, water level, bilge pump state, and all active leaks to the newly joined client.
	_sync_water_level.rpc_id(peer_id, water_level)
	_sync_pump_state.rpc_id(peer_id, pump_active, pump_time_remaining, pump_cooldown_remaining, current_net_drain)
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

	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	if run_mgr and run_mgr.has_method("reset_run_on_server"):
		run_mgr.reset_run_on_server()
	elif _leak_slots.size() > 0:
		encounter_active = true
		_spawn_leak_rpc.rpc(0, 0.0, 0)

	current_net_drain = calculate_leak_drain(active_leaks_container.get_child_count())
	_sync_pump_state.rpc(pump_active, pump_time_remaining, pump_cooldown_remaining, current_net_drain)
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

	if is_inside_tree() and initial_progress <= 0.0:
		SfxBus.play(get_tree(), "leak_spawn")
		CameraShake.shake(get_tree(), 0.28)

	_update_hud()


@rpc("authority", "call_local", "reliable")
func _remove_leak_rpc(slot_index: int) -> void:
	if not active_leaks_container:
		return

	var leak := active_leaks_container.get_node_or_null(_leak_node_name(slot_index))
	if leak:
		if is_inside_tree() and not is_game_over:
			var run_mgr := get_tree().get_first_node_in_group("run_manager")
			var in_encounter: bool = encounter_active or (run_mgr != null and int(run_mgr.get("phase")) == 1)
			if in_encounter:
				SfxBus.play(get_tree(), "repair_complete")
		active_leaks_container.remove_child(leak)
		leak.queue_free()

	_update_hud()


@rpc("authority", "call_local", "reliable")
func _sync_hull_state(hp: float, game_over: bool) -> void:
	var became_game_over: bool = not is_game_over and game_over
	hull_integrity = clampf(hp, 0.0, 100.0)
	is_game_over = game_over
	if became_game_over and is_inside_tree():
		SfxBus.play(get_tree(), "hull_breach")
		CameraShake.shake(get_tree(), 0.75)
	refresh_player_locks()
	_update_hud()


@rpc("authority", "call_local", "reliable")
func _sync_water_level(level: float) -> void:
	water_level = clampf(level, 0.0, 1.0)


@rpc("authority", "call_local", "reliable")
func _sync_pump_state(active: bool, time_left: float, cooldown_left: float, net_drain: float) -> void:
	var became_active: bool = not pump_active and active
	pump_active = active
	pump_time_remaining = maxf(0.0, time_left)
	pump_cooldown_remaining = maxf(0.0, cooldown_left)
	current_net_drain = net_drain
	if became_active and is_inside_tree():
		SfxBus.play(get_tree(), "bilge_pump")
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
	encounter_active = false
	pump_active = false
	pump_time_remaining = 0.0
	pump_cooldown_remaining = 0.0
	current_net_drain = 0.0
	water_level = 0.0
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

	if drain_label:
		if current_net_drain > 0.01:
			drain_label.text = "Drain: -%.1f%%/s" % current_net_drain
			drain_label.modulate = Color(1.0, 0.45, 0.3, 1)
		elif current_net_drain < -0.01:
			drain_label.text = "Drain: +%.1f%%/s (Pumping)" % absf(current_net_drain)
			drain_label.modulate = Color(0.3, 0.9, 1.0, 1)
		else:
			drain_label.text = "Drain: 0.0%/s"
			drain_label.modulate = Color(0.75, 0.85, 0.9, 1)

	if pump_label:
		if pump_active:
			pump_label.text = "Bilge Pump: Active (%ds)" % int(ceil(pump_time_remaining))
			pump_label.modulate = Color(0.3, 0.9, 1.0, 1)
		elif pump_cooldown_remaining > 0.0:
			pump_label.text = "Bilge Pump: Cooldown (%ds)" % int(ceil(pump_cooldown_remaining))
			pump_label.modulate = Color(0.98, 0.8, 0.25, 1)
		else:
			pump_label.text = "Bilge Pump: Ready"
			pump_label.modulate = Color(0.45, 0.95, 0.55, 1)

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
		return

	var bilge_pump := get_parent().get_node_or_null("Stations/BilgePump") as InteractableStation
	if bilge_pump and bilge_pump.is_player_in_range(local_player):
		repair_hint_panel.show()
		if pump_active:
			repair_hint_label.text = "Bilge Pump Active (%ds)" % int(ceil(pump_time_remaining))
		elif pump_cooldown_remaining > 0.0:
			repair_hint_label.text = "Bilge Pump Cooling Down (%ds)" % int(ceil(pump_cooldown_remaining))
		else:
			repair_hint_label.text = "Press [E] to activate Bilge Pump"
		return

	# Show fire prompt at a loaded TorpedoTube or HelmConsole during an active encounter.
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	var in_sector: bool = run_mgr == null or (run_mgr.has_method("is_encounter_active") and run_mgr.is_encounter_active())
	if in_sector:
		var tube := get_parent().get_node_or_null("Stations/TorpedoTubeVisual") as InteractableStation
		var helm := get_parent().get_node_or_null("Stations/HelmConsoleVisual") as InteractableStation
		if tube and tube.get("is_loaded") == true:
			if tube.is_player_in_range(local_player) or (helm and helm.is_player_in_range(local_player)):
				repair_hint_panel.show()
				repair_hint_label.text = "Press [E] to FIRE TORPEDO (-8s)"
				return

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
