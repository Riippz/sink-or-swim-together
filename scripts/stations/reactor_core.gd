extends InteractableStation
## Reactor core station: toggles submarine reactor power mode across all peers.

@onready var status_label: Label3D = get_node_or_null("StatusLabel")

var is_boosted: bool = false


func _ready() -> void:
	super._ready()
	_update_visuals()
	multiplayer.peer_connected.connect(_on_peer_connected)


func _on_peer_connected(peer_id: int) -> void:
	if multiplayer.is_server():
		_sync_reactor_state.rpc_id(peer_id, is_boosted)


func _on_server_interact(player: Node3D) -> void:
	_sync_reactor_state.rpc(not is_boosted)
	print("[ReactorCore] Player %s toggled reactor boost: %s" % [player.name, str(not is_boosted)])


@rpc("authority", "call_local", "reliable")
func _sync_reactor_state(boosted: bool) -> void:
	is_boosted = boosted
	_update_visuals()


func _update_visuals() -> void:
	if not status_label:
		return

	if is_boosted:
		status_label.text = "BOOST"
		status_label.modulate = Color(0.25, 0.9, 1.0, 1)
	else:
		status_label.text = ""
