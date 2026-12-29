extends OmniLight3D

@export var pulse_speed: float = 4.0
@export var max_energy: float = 2.5


func _process(_delta: float) -> void:
	var t := (sin(Time.get_ticks_msec() * 0.001 * pulse_speed) + 1.0) * 0.5
	light_energy = lerp(0.2, max_energy, t)
