extends Node3D
## Simple forward-moving torpedo projectile fired by a TorpedoTube.

@export var speed: float = 18.0
@export var lifetime: float = 3.0

var _elapsed: float = 0.0


func _physics_process(delta: float) -> void:
	# Move forward along local -Z axis.
	global_position += -global_transform.basis.z * speed * delta

	_elapsed += delta
	if _elapsed >= lifetime:
		queue_free()
