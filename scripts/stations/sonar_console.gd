extends InteractableStation
## Sonar console station: emits a networked sonar ping with a short cooldown.

@export var ping_cooldown: float = 2.0

@onready var status_label: Label3D = get_node_or_null("StatusLabel")

var _cooldown_remaining: float = 0.0


func _process(delta: float) -> void:
	if _cooldown_remaining > 0.0:
		_cooldown_remaining = maxf(0.0, _cooldown_remaining - delta)
		if _cooldown_remaining == 0.0 and status_label:
			status_label.text = ""


func _on_server_interact(player: Node3D) -> void:
	if _cooldown_remaining > 0.0:
		return

	var peer_id: int = player.get_multiplayer_authority()
	_trigger_ping.rpc(peer_id)


@rpc("authority", "call_local", "reliable")
func _trigger_ping(peer_id: int) -> void:
	_cooldown_remaining = ping_cooldown
	print("[SonarConsole] Ping emitted by player %d" % peer_id)
	if status_label:
		status_label.text = "PING!"
		status_label.modulate = Color(0.2, 0.95, 0.45, 1)
