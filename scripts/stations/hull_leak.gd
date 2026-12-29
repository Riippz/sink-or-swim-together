class_name HullLeak
extends InteractableStation
## Networked hull leak repaired by holding interact (E) inside its interaction zone.
## Uses leak_patch.blend when available, falling back to a red cylinder mesh.

signal repaired(leak: HullLeak)

const LEAK_PATCH_PATH: String = "res://assets/models/props/leak_patch.blend"

@export var repair_rate: float = 35.0
@export var sync_interval: float = 0.1

@onready var visual_root: Node3D = $VisualRoot
@onready var fallback_mesh: MeshInstance3D = $VisualRoot/FallbackMesh
@onready var status_label: Label3D = $StatusLabel

var slot_index: int = -1
var repair_progress: float = 0.0
var active_repairer_peer_id: int = 0

var _sync_timer: float = 0.0


func _ready() -> void:
	super._ready()
	_setup_visual()
	_update_label()
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func setup_leak(p_slot_index: int, initial_progress: float = 0.0, initial_repairer_id: int = 0) -> void:
	slot_index = p_slot_index
	repair_progress = clampf(initial_progress, 0.0, 100.0)
	active_repairer_peer_id = initial_repairer_id
	_update_label()


func start_repair(player: Node3D) -> void:
	if not is_instance_valid(player):
		return

	var peer_id: int = player.get_multiplayer_authority()
	if multiplayer.is_server():
		_set_repairing_on_server(peer_id, true)
	else:
		_request_set_repairing.rpc_id(1, peer_id, true)


func stop_repair(player: Node3D) -> void:
	if not is_instance_valid(player):
		return

	var peer_id: int = player.get_multiplayer_authority()
	if multiplayer.is_server():
		_set_repairing_on_server(peer_id, false)
	else:
		_request_set_repairing.rpc_id(1, peer_id, false)


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or active_repairer_peer_id <= 0 or repair_progress >= 100.0:
		return

	# Ensure the repairing peer is still present and within range.
	var repairer := _find_player_by_peer_id(active_repairer_peer_id)
	if not is_instance_valid(repairer) or global_position.distance_to(repairer.global_position) > interaction_radius + 1.2:
		active_repairer_peer_id = 0
		_sync_repair_state.rpc(repair_progress, 0)
		return

	var speed_mult: float = 1.0
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	if run_mgr and run_mgr.has_method("get_repair_speed_multiplier"):
		speed_mult = float(run_mgr.get_repair_speed_multiplier())

	repair_progress = minf(100.0, repair_progress + repair_rate * speed_mult * delta)

	if repair_progress >= 100.0:
		active_repairer_peer_id = 0
		repaired.emit(self)
		return

	_sync_timer += delta
	if _sync_timer >= sync_interval:
		_sync_timer = 0.0
		_sync_repair_state.rpc(repair_progress, active_repairer_peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	if multiplayer.is_server() and active_repairer_peer_id == peer_id:
		active_repairer_peer_id = 0
		_sync_repair_state.rpc(repair_progress, 0)


func _on_server_interact(player: Node3D) -> void:
	_set_repairing_on_server(player.get_multiplayer_authority(), true)


@rpc("any_peer", "call_local", "reliable")
func _request_set_repairing(peer_id: int, is_repairing: bool) -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id != 0 and sender_id != peer_id:
		return

	_set_repairing_on_server(peer_id, is_repairing)


func _set_repairing_on_server(peer_id: int, is_repairing: bool) -> void:
	if is_repairing:
		if repair_progress >= 100.0 or _is_game_over():
			return

		var player := _find_player_by_peer_id(peer_id)
		if not is_instance_valid(player):
			return
		if global_position.distance_to(player.global_position) > interaction_radius + 1.0:
			return

		# Claim the leak if unoccupied (or already held by this peer).
		if active_repairer_peer_id == 0 or active_repairer_peer_id == peer_id:
			active_repairer_peer_id = peer_id
			_sync_timer = 0.0
			_sync_repair_state.rpc(repair_progress, active_repairer_peer_id)
	else:
		if active_repairer_peer_id == peer_id:
			active_repairer_peer_id = 0
			_sync_repair_state.rpc(repair_progress, 0)


@rpc("authority", "call_local", "reliable")
func _sync_repair_state(progress: float, repairer_peer_id: int) -> void:
	var prev_progress: float = repair_progress
	repair_progress = clampf(progress, 0.0, 100.0)
	active_repairer_peer_id = repairer_peer_id
	if is_inside_tree() and active_repairer_peer_id > 0 and repair_progress > prev_progress:
		SfxBus.play(get_tree(), "repair_tick")
	_update_label()


func _setup_visual() -> void:
	if not visual_root:
		return

	if ResourceLoader.exists(LEAK_PATCH_PATH):
		var patch_scene := load(LEAK_PATCH_PATH) as PackedScene
		if patch_scene:
			var instance := patch_scene.instantiate()
			visual_root.add_child(instance)
			if fallback_mesh:
				fallback_mesh.hide()


func _update_label() -> void:
	if not status_label:
		return

	var pct: int = int(round(repair_progress))
	if active_repairer_peer_id > 0:
		status_label.text = "REPAIRING %d%%" % pct
		status_label.modulate = Color(0.35, 0.95, 0.55, 1)
	else:
		status_label.text = "LEAK %d%%" % pct
		status_label.modulate = Color(1.0, 0.3, 0.25, 1)
