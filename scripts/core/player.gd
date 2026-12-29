extends CharacterBody3D
## Networked player controller for Sink or Swim Together.
## Authority is assigned per-peer using the node's name (peer ID).

@export var move_speed: float = 6.0
@export var turn_speed: float = 12.0
@export var torpedo_pickup_scene: PackedScene = preload("res://scenes/stations/TorpedoPickup.tscn")

@onready var carry_slot: Marker3D = $CarrySlot

var carried_item: Node3D = null
var carried_item_type: String = ""

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")


func _enter_tree() -> void:
	# Assign authority before MultiplayerSynchronizer initializes in _ready().
	if name.is_valid_int():
		set_multiplayer_authority(name.to_int())


func _ready() -> void:
	# Vary capsule tint by peer ID for easy visual identification during testing.
	var mesh_instance: MeshInstance3D = $MeshInstance3D
	if mesh_instance:
		var mat := StandardMaterial3D.new()
		var peer_id := get_multiplayer_authority()
		mat.albedo_color = Color.from_hsv(fmod(float(peer_id) * 0.27, 1.0), 0.65, 0.9)
		mesh_instance.material_override = mat

	# Sync existing carried item to late-joining peers.
	multiplayer.peer_connected.connect(_on_peer_connected)


func _on_peer_connected(peer_id: int) -> void:
	if multiplayer.is_server() and carried_item_type != "":
		set_carried_item_rpc.rpc_id.call_deferred(peer_id, carried_item_type)


func _physics_process(delta: float) -> void:
	# Only the owning peer simulates movement; remote peers receive updates via MultiplayerSynchronizer.
	if not is_multiplayer_authority():
		return

	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0

	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := Vector3(input_dir.x, 0.0, input_dir.y)

	if direction.length_squared() > 0.001:
		direction = direction.normalized()
		velocity.x = direction.x * move_speed
		velocity.z = direction.z * move_speed

		# Rotate smoothly toward movement direction (-Z is forward in Godot).
		var target_yaw := atan2(-direction.x, -direction.z)
		rotation.y = lerp_angle(rotation.y, target_yaw, clampf(turn_speed * delta, 0.0, 1.0))
	else:
		velocity.x = move_toward(velocity.x, 0.0, move_speed)
		velocity.z = move_toward(velocity.z, 0.0, move_speed)

	move_and_slide()


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return

	if event.is_action_pressed("interact"):
		_try_interact()


func is_carrying_item() -> bool:
	return carried_item_type != ""


func get_carried_item_type() -> String:
	return carried_item_type


## Called by the server to synchronize what item this player is carrying across all peers.
@rpc("any_peer", "call_local", "reliable")
func set_carried_item_rpc(item_type: String) -> void:
	# Only accept state updates originating from the server/host (peer 1 or direct local server call).
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id != 0 and sender_id != 1:
		return

	_apply_carried_item(item_type)


func _apply_carried_item(item_type: String) -> void:
	if is_instance_valid(carried_item):
		carried_item.queue_free()
		carried_item = null

	carried_item_type = item_type

	if item_type == "torpedo" and torpedo_pickup_scene:
		var pickup := torpedo_pickup_scene.instantiate() as TorpedoPickup
		if pickup:
			pickup.attach_to_player(self, get_multiplayer_authority())
			carried_item = pickup


func _try_interact() -> void:
	var closest_station: InteractableStation = _find_closest_station()
	if closest_station:
		closest_station.interact(self)


func _find_closest_station() -> InteractableStation:
	var closest: InteractableStation = null
	var closest_dist_sq: float = INF

	for node in get_tree().get_nodes_in_group("interactable_stations"):
		var station := node as InteractableStation
		if not station or not station.is_player_in_range(self):
			continue

		var dist_sq := global_position.distance_squared_to(station.global_position)
		if dist_sq < closest_dist_sq:
			closest_dist_sq = dist_sq
			closest = station

	return closest
