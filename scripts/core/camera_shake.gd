class_name CameraShake
extends Camera3D
## Damped trauma-based 3D camera shake. Safe if Camera3D is absent or outside the tree.

@export var trauma_decay: float = 2.4
@export var max_offset: Vector3 = Vector3(0.28, 0.22, 0.14)
@export var max_roll_rad: float = 0.022

var _base_position: Vector3 = Vector3.ZERO
var _base_rotation: Vector3 = Vector3.ZERO
var _trauma: float = 0.0


## Safe static helper to add clamped trauma to the active CameraShake node.
static func shake(tree: SceneTree, amount: float) -> void:
	if tree == null:
		return
	var cam := tree.get_first_node_in_group("camera_shake") as CameraShake
	if cam and cam.is_inside_tree():
		cam.add_trauma(amount)


func _ready() -> void:
	add_to_group("camera_shake")
	_base_position = position
	_base_rotation = rotation


func add_trauma(amount: float) -> void:
	if not is_inside_tree():
		return
	_trauma = clampf(_trauma + maxf(0.0, amount), 0.0, 1.0)


func _process(delta: float) -> void:
	if _trauma <= 0.0:
		return

	_trauma = maxf(0.0, _trauma - trauma_decay * delta)
	if _trauma <= 0.0:
		position = _base_position
		rotation = _base_rotation
		return

	var strength: float = _trauma * _trauma
	position = _base_position + Vector3(
		randf_range(-1.0, 1.0) * max_offset.x * strength,
		randf_range(-1.0, 1.0) * max_offset.y * strength,
		randf_range(-1.0, 1.0) * max_offset.z * strength
	)
	rotation = _base_rotation + Vector3(
		0.0,
		0.0,
		randf_range(-1.0, 1.0) * max_roll_rad * strength
	)
