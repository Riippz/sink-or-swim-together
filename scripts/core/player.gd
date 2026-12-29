extends CharacterBody3D
## Networked player controller for Sink or Swim Together.
## Authority is assigned per-peer using the node's name (peer ID).

const ANIM_IDLE: String = "idle"
const ANIM_WALK: String = "walk"
const ANIM_CARRY_WALK: String = "carry_walk"
const ANIM_REPAIR_HOLD: String = "repair_hold"
const ANIM_BLEND_TIME: float = 0.15

@export var move_speed: float = 6.0
@export var turn_speed: float = 12.0
@export var torpedo_pickup_scene: PackedScene = preload("res://scenes/stations/TorpedoPickup.tscn")

@onready var crew_model: Node3D = $CrewModel
@onready var carry_slot: Marker3D = $CarrySlot

var carried_item: Node3D = null
var carried_item_type: String = ""

## Synced via MultiplayerSynchronizer so remote peers play matching clips.
var current_anim: String = ANIM_IDLE:
	set(value):
		if current_anim == value:
			return
		current_anim = value
		_play_anim(current_anim)

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _repairing_leak: HullLeak = null
var _anim_player: AnimationPlayer = null
var _input_locked: bool = false
var _splash_particles: GPUParticles3D = null
var _foam_particles: GPUParticles3D = null
var _last_splash_pos: Vector3 = Vector3.ZERO
var _last_splash_dir: Vector2 = Vector2.ZERO
var _stride_phase: float = 0.0
var _step_foot_side: float = 1.0
var _splash_cooldown: float = 0.0


func _enter_tree() -> void:
	# Assign authority before MultiplayerSynchronizer initializes in _ready().
	if name.is_valid_int():
		set_multiplayer_authority(name.to_int())


func _ready() -> void:
	_apply_peer_tint()
	_setup_animations()
	_setup_splash_particles()
	_play_anim(current_anim)
	_last_splash_pos = global_position

	# Sync existing carried item to late-joining peers.
	multiplayer.peer_connected.connect(_on_peer_connected)


func _on_peer_connected(peer_id: int) -> void:
	if multiplayer.is_server() and carried_item_type != "":
		set_carried_item_rpc.rpc_id.call_deferred(peer_id, carried_item_type)


func _process(delta: float) -> void:
	_update_water_splashes(delta)


func _physics_process(delta: float) -> void:
	# Only the owning peer simulates movement; remote peers receive updates via MultiplayerSynchronizer.
	if not is_multiplayer_authority():
		return

	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0

	# Freeze horizontal movement and animations while Game Over is active.
	if _input_locked:
		if _repairing_leak != null:
			_end_repair()
		velocity.x = 0.0
		velocity.z = 0.0
		move_and_slide()
		current_anim = ANIM_IDLE
		return

	# Validate active hold-to-repair state; release cleanly on key-up, exit, or completion.
	if _repairing_leak != null:
		if not _has_active_leak() or not Input.is_action_pressed("interact") or not _repairing_leak.is_player_in_range(self):
			_end_repair()

	# Lock horizontal movement while holding E to repair a hull leak.
	if _has_active_leak():
		velocity.x = 0.0
		velocity.z = 0.0
		var to_leak := _repairing_leak.global_position - global_position
		to_leak.y = 0.0
		if to_leak.length_squared() > 0.001:
			var target_yaw := atan2(-to_leak.x, -to_leak.z)
			rotation.y = lerp_angle(rotation.y, target_yaw, clampf(turn_speed * delta, 0.0, 1.0))
		move_and_slide()
		_update_animation_state()
		return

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
	_update_animation_state()


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority() or _input_locked:
		return

	if event.is_action_pressed("interact") and not event.is_echo():
		_try_interact()
	elif event.is_action_released("interact"):
		if _repairing_leak != null:
			_end_repair()


func is_carrying_item() -> bool:
	return carried_item_type != ""


func get_carried_item_type() -> String:
	return carried_item_type


func is_repairing() -> bool:
	return _has_active_leak()


func _has_active_leak() -> bool:
	return is_instance_valid(_repairing_leak) and _repairing_leak.is_inside_tree()


## Locks or unlocks local player movement and interaction (e.g., during Game Over).
func set_input_locked(locked: bool) -> void:
	_input_locked = locked
	if locked:
		if _repairing_leak != null:
			_end_repair()
		velocity.x = 0.0
		velocity.z = 0.0
		if is_multiplayer_authority():
			current_anim = ANIM_IDLE


## Called by the server on restart to reset position, carried item, and unlock controls.
@rpc("any_peer", "call_local", "reliable")
func reset_for_restart_rpc(spawn_pos: Vector3) -> void:
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id != 0 and sender_id != 1:
		return

	_input_locked = false
	_repairing_leak = null
	_apply_carried_item("")
	global_position = spawn_pos
	rotation = Vector3.ZERO
	velocity = Vector3.ZERO
	if is_multiplayer_authority():
		current_anim = ANIM_IDLE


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


func _update_animation_state() -> void:
	var target_anim: String = ANIM_IDLE
	var horizontal_speed_sq: float = velocity.x * velocity.x + velocity.z * velocity.z

	if is_repairing():
		target_anim = ANIM_REPAIR_HOLD
	elif horizontal_speed_sq > 0.04:
		target_anim = ANIM_CARRY_WALK if is_carrying_item() else ANIM_WALK

	current_anim = target_anim


func _setup_animations() -> void:
	if not crew_model:
		return

	_anim_player = crew_model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if not _anim_player:
		return

	# Ensure all character loop clips repeat continuously.
	for clip_name in [ANIM_IDLE, ANIM_WALK, ANIM_CARRY_WALK, ANIM_REPAIR_HOLD]:
		if _anim_player.has_animation(clip_name):
			var anim := _anim_player.get_animation(clip_name)
			if anim:
				anim.loop_mode = Animation.LOOP_LINEAR


func _play_anim(clip_name: String) -> void:
	if not _anim_player or not _anim_player.has_animation(clip_name):
		return
	if _anim_player.current_animation == clip_name and _anim_player.is_playing():
		return

	_anim_player.play(clip_name, ANIM_BLEND_TIME)


func _apply_peer_tint() -> void:
	if not crew_model:
		return

	var peer_id: int = get_multiplayer_authority()
	var suit_color := Color.from_hsv(fmod(float(peer_id) * 0.27, 1.0), 0.65, 0.9)
	_tint_suit_meshes(crew_model, suit_color)


func _tint_suit_meshes(node: Node, suit_color: Color) -> void:
	if node is MeshInstance3D:
		var mesh_node := node as MeshInstance3D
		if mesh_node.mesh:
			var is_suit_part: bool = mesh_node.name == "Torso" or mesh_node.name == "Helmet"
			for surface_idx in range(mesh_node.mesh.get_surface_count()):
				var mat := mesh_node.get_active_material(surface_idx)
				if mat is BaseMaterial3D and (mat.resource_name == "CrewSuit" or is_suit_part):
					var tinted := mat.duplicate() as BaseMaterial3D
					tinted.albedo_color = suit_color
					mesh_node.set_surface_override_material(surface_idx, tinted)

	for child in node.get_children():
		_tint_suit_meshes(child, suit_color)


func _setup_splash_particles() -> void:
	# 1. Heavy water droplet spray bursting upward and outward.
	var droplets := GPUParticles3D.new()
	droplets.name = "SplashParticles"
	droplets.emitting = false
	droplets.one_shot = true
	droplets.explosiveness = 0.9
	droplets.amount = 28
	droplets.lifetime = 0.48
	droplets.position = Vector3(0.0, 0.08, 0.0)

	var drop_proc := ParticleProcessMaterial.new()
	drop_proc.direction = Vector3(0.0, 1.0, 0.0)
	drop_proc.spread = 68.0
	drop_proc.initial_velocity_min = 2.2
	drop_proc.initial_velocity_max = 4.5
	drop_proc.gravity = Vector3(0.0, -10.5, 0.0)
	drop_proc.scale_min = 0.5
	drop_proc.scale_max = 1.45
	drop_proc.color = Color(0.84, 0.96, 1.0, 0.92)
	droplets.process_material = drop_proc

	var drop_mesh := SphereMesh.new()
	drop_mesh.radius = 0.065
	drop_mesh.height = 0.13
	drop_mesh.radial_segments = 8
	drop_mesh.rings = 4
	var drop_mat := StandardMaterial3D.new()
	drop_mat.albedo_color = Color(0.86, 0.97, 1.0, 0.9)
	drop_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	drop_mat.roughness = 0.12
	drop_mesh.material = drop_mat
	droplets.draw_pass_1 = drop_mesh

	add_child(droplets)
	_splash_particles = droplets

	# 2. Quick white foam puffs expanding around the player's feet.
	var foam := GPUParticles3D.new()
	foam.name = "SplashFoamParticles"
	foam.emitting = false
	foam.one_shot = true
	foam.explosiveness = 0.85
	foam.amount = 12
	foam.lifetime = 0.36
	foam.position = Vector3(0.0, 0.08, 0.0)

	var foam_proc := ParticleProcessMaterial.new()
	foam_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	foam_proc.emission_ring_axis = Vector3(0.0, 1.0, 0.0)
	foam_proc.emission_ring_radius = 0.36
	foam_proc.emission_ring_inner_radius = 0.12
	foam_proc.emission_ring_height = 0.05
	foam_proc.direction = Vector3(0.0, 0.35, 0.0)
	foam_proc.spread = 85.0
	foam_proc.initial_velocity_min = 0.7
	foam_proc.initial_velocity_max = 1.6
	foam_proc.gravity = Vector3(0.0, -1.8, 0.0)
	foam_proc.scale_min = 0.7
	foam_proc.scale_max = 1.5
	foam_proc.color = Color(0.95, 0.99, 1.0, 0.8)
	foam.process_material = foam_proc

	var foam_mesh := SphereMesh.new()
	foam_mesh.radius = 0.095
	foam_mesh.height = 0.11
	foam_mesh.radial_segments = 8
	foam_mesh.rings = 4
	var foam_mat := StandardMaterial3D.new()
	foam_mat.albedo_color = Color(0.94, 0.98, 1.0, 0.78)
	foam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	foam_mat.roughness = 0.35
	foam_mesh.material = foam_mat
	foam.draw_pass_1 = foam_mesh

	add_child(foam)
	_foam_particles = foam


func _update_water_splashes(delta: float) -> void:
	if not is_inside_tree() or not is_instance_valid(_splash_particles):
		return

	_splash_cooldown = maxf(0.0, _splash_cooldown - delta)
	var cur_pos := global_position
	var delta_xz := Vector2(cur_pos.x - _last_splash_pos.x, cur_pos.z - _last_splash_pos.z)
	var moved: float = delta_xz.length()
	_last_splash_pos = cur_pos

	if _splash_cooldown > 0.0:
		return

	var hull_mgr := get_tree().get_first_node_in_group("hull_manager")
	if not hull_mgr:
		return

	var w_level: float = float(hull_mgr.get("water_level"))
	if w_level <= 0.03:
		return

	var speed: float = moved / maxf(delta, 0.001)
	if speed <= 0.45:
		return

	var cur_dir := delta_xz / maxf(moved, 0.0001)
	var sharp_turn: bool = _last_splash_dir.length_squared() > 0.5 and _last_splash_dir.dot(cur_dir) < 0.45
	_last_splash_dir = cur_dir

	# Advance stride phase proportional to wading speed; fire a crisp step burst on each footfall.
	var prev_step: int = floori(_stride_phase)
	_stride_phase += speed * 0.62 * delta
	var stepped: bool = floori(_stride_phase) > prev_step

	if (stepped or sharp_turn) and _splash_cooldown <= 0.0:
		_step_foot_side = -_step_foot_side
		var shallow_boost: float = lerpf(1.15, 0.85, clampf(w_level, 0.0, 1.0))
		var intensity: float = clampf(((speed - 0.35) / 4.5) * shallow_boost, 0.32, 1.0)
		if sharp_turn:
			intensity = 1.0

		var surface_y: float = lerpf(0.04, 0.62, w_level)
		# Alternate slightly left/right at the lifting foot for a natural wading cadence.
		var foot_offset := Vector3(_step_foot_side * 0.18, surface_y, 0.08)

		_splash_particles.position = foot_offset
		_splash_particles.amount_ratio = intensity
		_splash_particles.restart()
		_splash_particles.emitting = true

		if is_instance_valid(_foam_particles):
			_foam_particles.position = foot_offset
			_foam_particles.amount_ratio = clampf(intensity * 0.7, 0.25, 0.75)
			_foam_particles.restart()
			_foam_particles.emitting = true

		_splash_cooldown = 0.08


func _try_interact() -> void:
	var closest_station: InteractableStation = _find_closest_station()
	if not closest_station:
		return

	if closest_station is HullLeak:
		_begin_repair(closest_station as HullLeak)
	else:
		closest_station.interact(self)


func _begin_repair(leak: HullLeak) -> void:
	if not is_instance_valid(leak) or not leak.is_inside_tree():
		return

	_repairing_leak = leak
	if not leak.tree_exiting.is_connected(_on_repairing_leak_exiting):
		leak.tree_exiting.connect(_on_repairing_leak_exiting, CONNECT_ONE_SHOT)
	leak.start_repair(self)


func _on_repairing_leak_exiting() -> void:
	_repairing_leak = null


func _end_repair() -> void:
	var leak := _repairing_leak
	_repairing_leak = null
	if is_instance_valid(leak):
		if leak.tree_exiting.is_connected(_on_repairing_leak_exiting):
			leak.tree_exiting.disconnect(_on_repairing_leak_exiting)
		if leak.is_inside_tree():
			leak.stop_repair(self)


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
