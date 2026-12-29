extends MeshInstance3D
## Drives volumetric interior FloodWater mesh height, dual procedural normal maps, organic foam noise,
## up to 4 active player Kelvin wakes (positions + XZ velocities), and up to 4 active HullLeak inflows.

@export var max_water_height: float = 0.62
@export var level_smooth_speed: float = 3.8

var _visual_level: float = 0.0
var _pump_blend: float = 0.0
var _last_player_pos: Dictionary = {}
var _last_player_vel: Dictionary = {}
var _player_stride_phase: Dictionary = {}
var _player_step_pulse: Dictionary = {}
var _shader_mat: ShaderMaterial = null


func _ready() -> void:
	_shader_mat = get_active_material(0) as ShaderMaterial
	if _shader_mat:
		_shader_mat = _shader_mat.duplicate() as ShaderMaterial
		_assign_procedural_textures(_shader_mat)
		set_surface_override_material(0, _shader_mat)
	visible = false


func _assign_procedural_textures(mat: ShaderMaterial) -> void:
	# 1. Broader swell normal map (seamless, built-in FastNoiseLite).
	var noise_a := FastNoiseLite.new()
	noise_a.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_a.seed = 101
	noise_a.frequency = 0.018
	noise_a.fractal_octaves = 4

	var tex_norm_a := NoiseTexture2D.new()
	tex_norm_a.width = 256
	tex_norm_a.height = 256
	tex_norm_a.seamless = true
	tex_norm_a.as_normal_map = true
	tex_norm_a.bump_strength = 5.2
	tex_norm_a.noise = noise_a
	mat.set_shader_parameter("normal_map_a", tex_norm_a)

	# 2. Finer high-frequency micro-ripple normal map (glittering specular reflections).
	var noise_b := FastNoiseLite.new()
	noise_b.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_b.seed = 202
	noise_b.frequency = 0.046
	noise_b.fractal_octaves = 4

	var tex_norm_b := NoiseTexture2D.new()
	tex_norm_b.width = 256
	tex_norm_b.height = 256
	tex_norm_b.seamless = true
	tex_norm_b.as_normal_map = true
	tex_norm_b.bump_strength = 4.6
	tex_norm_b.noise = noise_b
	mat.set_shader_parameter("normal_map_b", tex_norm_b)

	# 3. Seamless organic foam noise texture (breaks up wake, wall & leak foam into bubbles).
	var noise_foam := FastNoiseLite.new()
	noise_foam.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise_foam.seed = 303
	noise_foam.frequency = 0.052
	noise_foam.fractal_octaves = 4

	var tex_foam := NoiseTexture2D.new()
	tex_foam.width = 256
	tex_foam.height = 256
	tex_foam.seamless = true
	tex_foam.as_normal_map = false
	tex_foam.noise = noise_foam
	mat.set_shader_parameter("foam_noise_tex", tex_foam)


func _process(delta: float) -> void:
	if not is_inside_tree():
		return

	var hull_mgr := get_tree().get_first_node_in_group("hull_manager")
	var target_level: float = 0.0
	var is_pumping: bool = false
	if hull_mgr:
		target_level = clampf(float(hull_mgr.get("water_level")), 0.0, 1.0)
		is_pumping = hull_mgr.get("pump_active") == true

	_visual_level = lerpf(_visual_level, target_level, clampf(level_smooth_speed * delta, 0.0, 1.0))
	_pump_blend = lerpf(_pump_blend, 1.0 if is_pumping else 0.0, clampf(4.0 * delta, 0.0, 1.0))

	if _visual_level <= 0.004:
		visible = false
		return

	visible = true
	position.y = lerpf(0.025, max_water_height, _visual_level)

	if _shader_mat:
		var wake_data := _collect_player_wakes(delta)
		_shader_mat.set_shader_parameter("water_level", _visual_level)
		_shader_mat.set_shader_parameter("pump_drain_factor", _pump_blend)
		_shader_mat.set_shader_parameter("player_positions", wake_data[0])
		_shader_mat.set_shader_parameter("player_velocities", wake_data[1])
		_shader_mat.set_shader_parameter("leak_positions", _collect_active_leaks())


func _collect_player_wakes(delta: float) -> Array:
	var positions := PackedVector4Array()
	var velocities := PackedVector4Array()
	positions.resize(4)
	velocities.resize(4)
	for i in range(4):
		positions[i] = Vector4(0.0, -100.0, 0.0, 0.0)
		velocities[i] = Vector4.ZERO

	var scene_root := get_tree().current_scene
	if not scene_root:
		return [positions, velocities]

	var players_container := scene_root.get_node_or_null("Players")
	if not players_container:
		return [positions, velocities]

	var inv_dt: float = 1.0 / maxf(delta, 0.001)
	var active_ids: Dictionary = {}
	var slot: int = 0

	for child in players_container.get_children():
		if slot >= 4:
			break
		var p := child as Node3D
		if not is_instance_valid(p) or not p.is_inside_tree():
			continue

		var pid := p.get_instance_id()
		active_ids[pid] = true
		var cur_pos := p.global_position
		var prev_pos: Vector3 = _last_player_pos.get(pid, cur_pos)
		_last_player_pos[pid] = cur_pos

		var raw_vel := Vector2(cur_pos.x - prev_pos.x, cur_pos.z - prev_pos.z) * inv_dt
		var prev_vel: Vector2 = _last_player_vel.get(pid, Vector2.ZERO)
		var smooth_vel: Vector2 = prev_vel.lerp(raw_vel, clampf(14.0 * delta, 0.0, 1.0))
		_last_player_vel[pid] = smooth_vel

		var turn_impulse: float = clampf((raw_vel - prev_vel).length() * 0.14, 0.0, 1.0)

		# Advance rhythmic stride cadence and emit a decaying footstep splash pulse on each step.
		var speed: float = smooth_vel.length()
		var prev_phase: float = float(_player_stride_phase.get(pid, 0.0))
		var pulse: float = maxf(0.0, float(_player_step_pulse.get(pid, 0.0)) - 3.6 * delta)
		if speed > 0.4:
			var next_phase: float = prev_phase + speed * 0.62 * delta
			if floori(next_phase) > floori(prev_phase):
				pulse = clampf(speed / 4.8, 0.45, 1.0)
			_player_stride_phase[pid] = next_phase
		_player_step_pulse[pid] = pulse

		positions[slot] = Vector4(cur_pos.x, cur_pos.y, cur_pos.z, 1.0)
		velocities[slot] = Vector4(smooth_vel.x, smooth_vel.y, turn_impulse, pulse)
		slot += 1

	for pid in _last_player_pos.keys():
		if not active_ids.has(pid):
			_last_player_pos.erase(pid)
			_last_player_vel.erase(pid)
			_player_stride_phase.erase(pid)
			_player_step_pulse.erase(pid)

	return [positions, velocities]


func _collect_active_leaks() -> PackedVector4Array:
	var leaks := PackedVector4Array()
	leaks.resize(4)
	for i in range(4):
		leaks[i] = Vector4(0.0, -100.0, 0.0, 0.0)

	var active_leaks_container := get_parent().get_node_or_null("ActiveLeaks") if get_parent() else null
	if not active_leaks_container:
		return leaks

	var slot: int = 0
	for child in active_leaks_container.get_children():
		if slot >= 4:
			break
		var leak := child as Node3D
		if not is_instance_valid(leak) or not leak.is_inside_tree():
			continue
		var lp := leak.global_position
		leaks[slot] = Vector4(lp.x, lp.y, lp.z, 1.0)
		slot += 1

	return leaks
