extends InteractableStation
## Stern bilge pump station that activates HullManager's server-authoritative bilge pump.

@onready var status_label: Label3D = get_node_or_null("StatusLabel")
@onready var drain_particles: GPUParticles3D = get_node_or_null("DrainParticles")


func _process(_delta: float) -> void:
	if not is_inside_tree():
		return
	_update_visuals()


func _on_server_interact(player: Node3D) -> void:
	var hull_mgr := get_tree().get_first_node_in_group("hull_manager")
	if hull_mgr and hull_mgr.has_method("try_activate_pump"):
		hull_mgr.try_activate_pump(player.name)


func _update_visuals() -> void:
	var hull_mgr := get_tree().get_first_node_in_group("hull_manager")
	if not hull_mgr:
		return

	var is_pumping: bool = hull_mgr.get("pump_active") == true
	var w_level: float = float(hull_mgr.get("water_level"))

	if drain_particles:
		drain_particles.emitting = is_pumping and w_level > 0.01

	if not status_label:
		return

	if is_pumping:
		var secs: int = int(ceil(float(hull_mgr.get("pump_time_remaining"))))
		status_label.text = "PUMPING %ds" % secs
		status_label.modulate = Color(0.25, 0.9, 1.0, 1)
	elif float(hull_mgr.get("pump_cooldown_remaining")) > 0.0:
		var cd: int = int(ceil(float(hull_mgr.get("pump_cooldown_remaining"))))
		status_label.text = "COOLDOWN %ds" % cd
		status_label.modulate = Color(0.98, 0.78, 0.25, 1)
	else:
		status_label.text = "BILGE PUMP"
		status_label.modulate = Color(0.45, 0.95, 0.55, 1)
