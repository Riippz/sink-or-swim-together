extends Node
## Server-authoritative roguelike Run Manager for Sink or Swim Together.
## Manages PORT -> ENCOUNTER -> PERK_SELECT -> VICTORY / GAME_OVER progression and perk modifiers.

enum Phase {
	PORT,
	ENCOUNTER,
	PERK_SELECT,
	VICTORY,
	GAME_OVER,
}

const ROUTE_SHALLOW_REEF: String = "shallow_reef"
const ROUTE_ENEMY_PATROL: String = "enemy_patrol"
const ROUTE_REPAIR_DOCK: String = "repair_dock"

const PERK_FAST_WRENCH: String = "fast_wrench"
const PERK_REINFORCED_HULL: String = "reinforced_hull"
const PERK_TURBO_PUMP: String = "turbo_bilge_pump"

@export var max_sectors: int = 3
@export var encounter_duration: float = 45.0
@export var shallow_reef_leak_interval: float = 18.0
@export var enemy_patrol_leak_interval: float = 11.0
@export var repair_dock_heal: float = 30.0
@export var sync_interval: float = 0.25

@onready var hull_manager: Node = $"../HullManager"
@onready var sector_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/SectorLabel"
@onready var encounter_label: Label = $"../HullHUD/TopLeftMargin/PanelContainer/MarginContainer/VBoxContainer/EncounterLabel"
@onready var run_overlay: CenterContainer = $"../HullHUD/RunOverlayCenter"
@onready var overlay_title: Label = $"../HullHUD/RunOverlayCenter/PanelContainer/MarginContainer/VBoxContainer/OverlayTitleLabel"
@onready var overlay_subtitle: Label = $"../HullHUD/RunOverlayCenter/PanelContainer/MarginContainer/VBoxContainer/OverlaySubtitleLabel"
@onready var choice_btn_1: Button = $"../HullHUD/RunOverlayCenter/PanelContainer/MarginContainer/VBoxContainer/ChoiceButtons/ChoiceBtn1"
@onready var choice_btn_2: Button = $"../HullHUD/RunOverlayCenter/PanelContainer/MarginContainer/VBoxContainer/ChoiceButtons/ChoiceBtn2"
@onready var choice_btn_3: Button = $"../HullHUD/RunOverlayCenter/PanelContainer/MarginContainer/VBoxContainer/ChoiceButtons/ChoiceBtn3"
@onready var victory_restart_btn: Button = $"../HullHUD/RunOverlayCenter/PanelContainer/MarginContainer/VBoxContainer/VictoryRestartButton"
@onready var waiting_host_label: Label = $"../HullHUD/RunOverlayCenter/PanelContainer/MarginContainer/VBoxContainer/WaitingHostLabel"

var phase: int = Phase.PORT
var sector_depth: int = 1
var scrap: int = 0
var active_perks: Array[String] = []
var encounter_timer: float = 0.0
var next_leak_timer: float = 0.0
var current_route_name: String = ""

var _current_route_reward: int = 0
var _session_running: bool = false
var _sync_timer: float = 0.0
var _banner_panel: PanelContainer = null
var _banner_label: Label = null
var _banner_timer: float = 0.0


func _ready() -> void:
	add_to_group("run_manager")

	if choice_btn_1:
		choice_btn_1.pressed.connect(_on_choice_button_pressed.bind(0))
	if choice_btn_2:
		choice_btn_2.pressed.connect(_on_choice_button_pressed.bind(1))
	if choice_btn_3:
		choice_btn_3.pressed.connect(_on_choice_button_pressed.bind(2))
	if victory_restart_btn:
		victory_restart_btn.pressed.connect(_on_victory_restart_pressed)

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	if run_overlay:
		run_overlay.hide()
	_setup_floating_banner()
	_update_ui()


func _process(delta: float) -> void:
	_update_floating_banner(delta)

	var active_peer := _has_active_network_session()

	if active_peer and multiplayer.is_server() and not _session_running:
		_start_host_run()
	elif not active_peer and _session_running:
		_stop_session()
		return

	if not _session_running or not multiplayer.is_server():
		return

	# Sync GAME_OVER phase if hull breached during an encounter.
	if hull_manager and hull_manager.get("is_game_over") == true:
		if phase != Phase.GAME_OVER:
			phase = Phase.GAME_OVER
			_broadcast_run_state()
		return

	if phase != Phase.ENCOUNTER:
		return

	encounter_timer = maxf(0.0, encounter_timer - delta)
	next_leak_timer = hull_manager.get_next_leak_countdown() if hull_manager and hull_manager.has_method("get_next_leak_countdown") else 0.0

	if encounter_timer <= 0.0:
		_complete_encounter_on_server()
		return

	_sync_timer += delta
	if _sync_timer >= sync_interval:
		_sync_timer = 0.0
		_broadcast_run_state()


## --- Perk Modifier Getters ---

func get_perk_count(perk_id: String) -> int:
	var count: int = 0
	for p in active_perks:
		if p == perk_id:
			count += 1
	return count


func get_repair_speed_multiplier() -> float:
	# Fast Wrench: +35% leak repair speed per stack.
	return 1.0 + 0.35 * float(get_perk_count(PERK_FAST_WRENCH))


func get_drain_multiplier() -> float:
	# Reinforced Hull: -25% leak drain rate per stack (minimum 25% drain).
	return maxf(0.25, pow(0.75, float(get_perk_count(PERK_REINFORCED_HULL))))


func get_pump_duration_bonus() -> float:
	# Turbo Bilge Pump: +3s pump duration per stack.
	return 3.0 * float(get_perk_count(PERK_TURBO_PUMP))


func get_pump_cooldown_reduction() -> float:
	# Turbo Bilge Pump: -3s pump cooldown per stack.
	return 3.0 * float(get_perk_count(PERK_TURBO_PUMP))


## Returns true when players should be paused by a run overlay (PORT, PERK_SELECT, VICTORY, GAME_OVER).
func should_lock_players() -> bool:
	return _session_running and phase != Phase.ENCOUNTER


## Returns true while a sector encounter is actively running.
func is_encounter_active() -> bool:
	return _session_running and phase == Phase.ENCOUNTER


## Host-authoritative torpedo payoff: shaves time off the active sector timer and notifies all peers.
func apply_torpedo_hit_on_server(seconds_shaved: float = 8.0) -> void:
	if not is_inside_tree() or not multiplayer.is_server() or phase != Phase.ENCOUNTER:
		return

	encounter_timer = maxf(0.0, encounter_timer - seconds_shaved)
	_show_banner_rpc.rpc("TORPEDO FIRED! -%ds" % int(round(seconds_shaved)), 2.4)

	if encounter_timer <= 0.0:
		_complete_encounter_on_server()
	else:
		_broadcast_run_state()


@rpc("authority", "call_local", "reliable")
func _show_banner_rpc(message: String, duration: float) -> void:
	if not is_inside_tree() or not is_instance_valid(_banner_panel) or not is_instance_valid(_banner_label):
		return

	_banner_label.text = message
	_banner_panel.modulate = Color(1.0, 1.0, 1.0, 1.0)
	_banner_panel.show()
	_banner_timer = maxf(0.5, duration)


func _setup_floating_banner() -> void:
	var hull_hud := get_parent().get_node_or_null("HullHUD") if get_parent() else null
	if not hull_hud:
		return

	var anchor := CenterContainer.new()
	anchor.name = "FloatingBannerTop"
	anchor.set_anchors_preset(Control.PRESET_TOP_WIDE)
	anchor.offset_top = 18.0
	anchor.offset_bottom = 68.0
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var panel := PanelContainer.new()
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var lbl := Label.new()
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.modulate = Color(1.0, 0.82, 0.25, 1.0)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE

	margin.add_child(lbl)
	panel.add_child(margin)
	anchor.add_child(panel)
	hull_hud.add_child(anchor)

	_banner_panel = panel
	_banner_label = lbl


func _update_floating_banner(delta: float) -> void:
	if _banner_timer <= 0.0 or not is_instance_valid(_banner_panel):
		return

	_banner_timer = maxf(0.0, _banner_timer - delta)
	if _banner_timer <= 0.0:
		_banner_panel.hide()
	elif _banner_timer < 0.5:
		_banner_panel.modulate.a = _banner_timer / 0.5


## --- Host-Only Route & Perk RPCs ---

@rpc("any_peer", "call_local", "reliable")
func select_route_node_rpc(node_type: String) -> void:
	if not multiplayer.is_server() or phase != Phase.PORT:
		return

	# Only allow the host (local call or peer 1) to select a route.
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id != 0 and sender_id != 1:
		return

	match node_type:
		ROUTE_SHALLOW_REEF:
			_begin_encounter("Shallow Reef (Easy)", shallow_reef_leak_interval, 25)
		ROUTE_ENEMY_PATROL:
			_begin_encounter("Enemy Patrol (Normal)", enemy_patrol_leak_interval, 50)
		ROUTE_REPAIR_DOCK:
			if not _is_repair_dock_available():
				return
			if hull_manager and hull_manager.has_method("heal_hull_on_server"):
				hull_manager.heal_hull_on_server(repair_dock_heal)
			print("[RunManager] Docked at Repair Dock (+%.0f%% hull), advancing from sector %d" % [repair_dock_heal, sector_depth])
			if sector_depth >= max_sectors:
				phase = Phase.VICTORY
			else:
				sector_depth += 1
				phase = Phase.PORT
			_broadcast_run_state()


@rpc("any_peer", "call_local", "reliable")
func select_perk_rpc(perk_id: String) -> void:
	if not multiplayer.is_server() or phase != Phase.PERK_SELECT:
		return

	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id != 0 and sender_id != 1:
		return

	if perk_id not in [PERK_FAST_WRENCH, PERK_REINFORCED_HULL, PERK_TURBO_PUMP]:
		return

	active_perks.append(perk_id)
	sector_depth += 1
	phase = Phase.PORT
	print("[RunManager] Selected perk '%s' -> advancing to Port (Sector %d/%d)" % [perk_id, sector_depth, max_sectors])
	_broadcast_run_state()


## Called by HullManager when the host restarts the game.
func reset_run_on_server() -> void:
	if not multiplayer.is_server():
		return

	phase = Phase.PORT
	sector_depth = 1
	scrap = 0
	active_perks.clear()
	encounter_timer = 0.0
	next_leak_timer = 0.0
	current_route_name = ""
	_current_route_reward = 0
	_sync_timer = 0.0
	_broadcast_run_state()


## --- Internal Server Flow ---

func _start_host_run() -> void:
	_session_running = true
	reset_run_on_server()


func _stop_session() -> void:
	_session_running = false
	phase = Phase.PORT
	sector_depth = 1
	scrap = 0
	active_perks.clear()
	encounter_timer = 0.0
	next_leak_timer = 0.0
	current_route_name = ""
	if run_overlay:
		run_overlay.hide()
	_setup_floating_banner()
	_update_ui()


func _begin_encounter(route_name: String, leak_interval: float, reward: int) -> void:
	current_route_name = route_name
	_current_route_reward = reward
	encounter_timer = encounter_duration
	next_leak_timer = leak_interval
	phase = Phase.ENCOUNTER
	_sync_timer = 0.0

	print("[RunManager] Starting Sector %d/%d: %s (leak every %.0fs)" % [sector_depth, max_sectors, route_name, leak_interval])
	if hull_manager and hull_manager.has_method("start_encounter"):
		hull_manager.start_encounter(leak_interval)

	_broadcast_run_state()


func _complete_encounter_on_server() -> void:
	scrap += _current_route_reward
	encounter_timer = 0.0
	next_leak_timer = 0.0

	if hull_manager and hull_manager.has_method("end_encounter_clear_leaks"):
		hull_manager.end_encounter_clear_leaks()

	if sector_depth >= max_sectors:
		phase = Phase.VICTORY
		print("[RunManager] VICTORY! Cleared all %d sectors (Scrap: %d)" % [max_sectors, scrap])
	else:
		phase = Phase.PERK_SELECT
		print("[RunManager] Sector %d cleared! (+%d scrap, total %d)" % [sector_depth, _current_route_reward, scrap])

	_broadcast_run_state()


func _broadcast_run_state() -> void:
	_sync_run_state.rpc(phase, sector_depth, scrap, active_perks, encounter_timer, next_leak_timer, current_route_name)


@rpc("authority", "call_local", "reliable")
func _sync_run_state(
	p_phase: int,
	p_sector: int,
	p_scrap: int,
	p_perks: Array,
	p_encounter_timer: float,
	p_next_leak_timer: float,
	p_route_name: String
) -> void:
	phase = p_phase
	sector_depth = p_sector
	scrap = p_scrap
	active_perks.clear()
	for perk in p_perks:
		active_perks.append(str(perk))
	encounter_timer = p_encounter_timer
	next_leak_timer = p_next_leak_timer
	current_route_name = p_route_name

	if _has_active_network_session():
		_session_running = true

	if hull_manager and hull_manager.has_method("refresh_player_locks"):
		hull_manager.refresh_player_locks()

	_update_ui()


func _on_peer_connected(peer_id: int) -> void:
	if not multiplayer.is_server() or not _session_running:
		return

	_sync_run_state.rpc_id(peer_id, phase, sector_depth, scrap, active_perks, encounter_timer, next_leak_timer, current_route_name)


func _on_connected_to_server() -> void:
	_session_running = true
	_update_ui()


func _on_server_disconnected() -> void:
	_stop_session()


## --- UI Handlers & Rendering ---

func _on_choice_button_pressed(idx: int) -> void:
	if not _has_active_network_session() or not multiplayer.is_server():
		return

	if phase == Phase.PORT:
		match idx:
			0:
				select_route_node_rpc(ROUTE_SHALLOW_REEF)
			1:
				select_route_node_rpc(ROUTE_ENEMY_PATROL)
			2:
				select_route_node_rpc(ROUTE_REPAIR_DOCK)
	elif phase == Phase.PERK_SELECT:
		match idx:
			0:
				select_perk_rpc(PERK_FAST_WRENCH)
			1:
				select_perk_rpc(PERK_REINFORCED_HULL)
			2:
				select_perk_rpc(PERK_TURBO_PUMP)


func _on_victory_restart_pressed() -> void:
	if not _has_active_network_session() or not multiplayer.is_server():
		return

	if hull_manager and hull_manager.has_method("request_host_restart"):
		hull_manager.request_host_restart()


func _is_repair_dock_available() -> bool:
	var hull_hp: float = float(hull_manager.get("hull_integrity")) if hull_manager else 100.0
	return hull_hp < 90.0 or sector_depth > 1


func _has_active_network_session() -> bool:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer is OfflineMultiplayerPeer:
		return false
	return peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _format_perks_summary() -> String:
	if active_perks.is_empty():
		return "Perks: None"

	var names: Array[String] = []
	var fw := get_perk_count(PERK_FAST_WRENCH)
	var rh := get_perk_count(PERK_REINFORCED_HULL)
	var tp := get_perk_count(PERK_TURBO_PUMP)
	if fw > 0:
		names.append("Fast Wrench x%d" % fw if fw > 1 else "Fast Wrench")
	if rh > 0:
		names.append("Reinforced Hull x%d" % rh if rh > 1 else "Reinforced Hull")
	if tp > 0:
		names.append("Turbo Pump x%d" % tp if tp > 1 else "Turbo Pump")
	return "Perks: %s" % ", ".join(names)


func _update_ui() -> void:
	if sector_label:
		sector_label.text = "Sector %d/%d | Scrap: %d" % [sector_depth, max_sectors, scrap]

	if encounter_label:
		match phase:
			Phase.PORT:
				encounter_label.text = "Port — Select Route"
				encounter_label.modulate = Color(0.75, 0.9, 1.0, 1)
			Phase.ENCOUNTER:
				var clear_s: int = int(ceil(encounter_timer))
				var leak_s: int = int(ceil(next_leak_timer))
				encounter_label.text = "Clear in %ds | Next Leak: %ds" % [clear_s, leak_s]
				encounter_label.modulate = Color(0.98, 0.85, 0.35, 1)
			Phase.PERK_SELECT:
				encounter_label.text = "Sector Cleared — Pick Perk"
				encounter_label.modulate = Color(0.45, 0.95, 0.55, 1)
			Phase.VICTORY:
				encounter_label.text = "Mission Complete!"
				encounter_label.modulate = Color(0.35, 0.95, 0.55, 1)
			Phase.GAME_OVER:
				encounter_label.text = "Hull Breached"
				encounter_label.modulate = Color(1.0, 0.3, 0.25, 1)

	if not run_overlay:
		return

	if not _session_running or phase == Phase.ENCOUNTER or phase == Phase.GAME_OVER:
		run_overlay.hide()
		return

	run_overlay.show()
	var is_host: bool = _has_active_network_session() and multiplayer.is_server()

	if overlay_subtitle:
		overlay_subtitle.text = "Scrap: %d  |  %s" % [scrap, _format_perks_summary()]

	if waiting_host_label:
		waiting_host_label.visible = not is_host

	match phase:
		Phase.PORT:
			if overlay_title:
				overlay_title.text = "PORT — ROUTE MAP (SECTOR %d/%d)" % [sector_depth, max_sectors]
			if victory_restart_btn:
				victory_restart_btn.hide()
			_configure_button(choice_btn_1, "Shallow Reef (Easy) — Slow leaks, +25 Scrap", true, is_host)
			_configure_button(choice_btn_2, "Enemy Patrol (Normal) — Fast leaks, +50 Scrap", true, is_host)
			var dock_ok := _is_repair_dock_available()
			_configure_button(choice_btn_3, "Repair Dock — Heal +30% Hull & Advance", dock_ok, is_host)

		Phase.PERK_SELECT:
			if overlay_title:
				overlay_title.text = "SECTOR %d CLEARED — CHOOSE A PERK" % sector_depth
			if victory_restart_btn:
				victory_restart_btn.hide()
			_configure_button(choice_btn_1, "Fast Wrench — +35% leak repair speed", true, is_host)
			_configure_button(choice_btn_2, "Reinforced Hull — -25% leak drain rate", true, is_host)
			_configure_button(choice_btn_3, "Turbo Bilge Pump — +3s duration, -3s cooldown", true, is_host)

		Phase.VICTORY:
			if overlay_title:
				overlay_title.text = "VICTORY!\nALL %d SECTORS CLEARED" % max_sectors
			_configure_button(choice_btn_1, "", false, false)
			_configure_button(choice_btn_2, "", false, false)
			_configure_button(choice_btn_3, "", false, false)
			if victory_restart_btn:
				victory_restart_btn.visible = is_host


func _configure_button(btn: Button, label_text: String, show_btn: bool, clickable: bool) -> void:
	if not btn:
		return
	btn.visible = show_btn
	btn.text = label_text
	btn.disabled = not clickable
