extends InteractableStation
## Torpedo tube station: loads a carried torpedo when EMPTY, fires a projectile when LOADED.

const ITEM_TYPE_TORPEDO: String = "torpedo"

@export var projectile_scene: PackedScene = preload("res://scenes/stations/TorpedoProjectile.tscn")

@onready var muzzle: Marker3D = $Muzzle
@onready var status_label: Label3D = $StatusLabel

var is_loaded: bool = false


func _ready() -> void:
	super._ready()
	add_to_group("torpedo_tubes")
	_update_visuals()
	multiplayer.peer_connected.connect(_on_peer_connected)


func _on_peer_connected(peer_id: int) -> void:
	# Keep late-joining clients in sync with the tube's current loaded state.
	if multiplayer.is_server():
		_sync_loaded_state.rpc_id(peer_id, is_loaded)


func reset_station_on_server() -> void:
	if multiplayer.is_server() and is_loaded:
		_sync_loaded_state.rpc(false)


func _on_server_interact(player: Node3D) -> void:
	if not is_loaded:
		if not player.has_method("get_carried_item_type") or not player.has_method("set_carried_item_rpc"):
			return

		if player.get_carried_item_type() != ITEM_TYPE_TORPEDO:
			return

		# Consume the torpedo from the player's CarrySlot and mark tube as loaded.
		player.set_carried_item_rpc.rpc("")
		_sync_loaded_state.rpc(true)
		print("[TorpedoTube] Loaded by player %s" % player.name)
	else:
		try_fire_on_server(player.name)


## Host-authoritative firing entry point (callable from TorpedoTube or HelmConsole).
func try_fire_on_server(firer_name: String) -> bool:
	if not is_inside_tree() or not multiplayer.is_server() or not is_loaded or _is_game_over():
		return false

	# Only allow firing during an active sector encounter when RunManager is present.
	var run_mgr := get_tree().get_first_node_in_group("run_manager")
	if run_mgr and run_mgr.has_method("is_encounter_active") and not run_mgr.is_encounter_active():
		return false

	# Flip state immediately on the host to prevent double-firing on the same frame.
	is_loaded = false
	_sync_loaded_state.rpc(false)
	if is_instance_valid(muzzle) and muzzle.is_inside_tree():
		_spawn_projectile.rpc(muzzle.global_transform)

	if run_mgr and run_mgr.has_method("apply_torpedo_hit_on_server"):
		run_mgr.apply_torpedo_hit_on_server(8.0)

	print("[TorpedoTube] Fired by player %s" % firer_name)
	return true


@rpc("authority", "call_local", "reliable")
func _sync_loaded_state(loaded: bool) -> void:
	is_loaded = loaded
	_update_visuals()


@rpc("authority", "call_local", "reliable")
func _spawn_projectile(spawn_transform: Transform3D) -> void:
	if not is_inside_tree() or not projectile_scene:
		return

	var projectile := projectile_scene.instantiate() as Node3D
	var target_root: Node = get_tree().current_scene if get_tree().current_scene else get_parent()
	target_root.add_child(projectile)
	projectile.global_transform = spawn_transform

	SfxBus.play(get_tree(), "torpedo_fire")
	CameraShake.shake(get_tree(), 0.5)


func _update_visuals() -> void:
	if not status_label:
		return

	if is_loaded:
		status_label.text = "LOADED"
		status_label.modulate = Color(0.35, 0.95, 0.4, 1)
	else:
		status_label.text = "EMPTY"
		status_label.modulate = Color(0.95, 0.85, 0.4, 1)
