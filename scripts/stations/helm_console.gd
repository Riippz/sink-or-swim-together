extends InteractableStation
## Helm console station: lets a crew member man or release submarine steering.

@onready var status_label: Label3D = get_node_or_null("StatusLabel")

var active_peer_id: int = 0


func _ready() -> void:
	super._ready()
	_update_visuals()
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func _on_peer_connected(peer_id: int) -> void:
	if multiplayer.is_server():
		_sync_pilot.rpc_id(peer_id, active_peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	if multiplayer.is_server() and active_peer_id == peer_id:
		_sync_pilot.rpc(0)


func _on_server_interact(player: Node3D) -> void:
	if not is_inside_tree():
		return

	# If any torpedo tube is loaded during an active sector, pressing E at the helm fires it.
	for node in get_tree().get_nodes_in_group("torpedo_tubes"):
		if is_instance_valid(node) and node.has_method("try_fire_on_server"):
			if node.try_fire_on_server(player.name):
				return

	var peer_id: int = player.get_multiplayer_authority()
	if active_peer_id == 0:
		_sync_pilot.rpc(peer_id)
		print("[HelmConsole] Player %d manned the helm" % peer_id)
	elif active_peer_id == peer_id:
		_sync_pilot.rpc(0)
		print("[HelmConsole] Player %d released the helm" % peer_id)


@rpc("authority", "call_local", "reliable")
func _sync_pilot(peer_id: int) -> void:
	active_peer_id = peer_id
	_update_visuals()


func _update_visuals() -> void:
	if not status_label:
		return

	if active_peer_id > 0:
		status_label.text = "PILOT P%d" % active_peer_id
		status_label.modulate = Color(0.25, 0.85, 1.0, 1)
	else:
		status_label.text = ""
