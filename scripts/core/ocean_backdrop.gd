extends Node3D
## Looping 3D underwater seabed parallax backdrop + drifting marine snow.
## Scrolls 3 seamless terrain segments horizontally behind/below the submarine.

@export var scroll_speed: float = 3.2
@export_enum("Left:-1", "Right:1") var direction: int = 1
@export var segment_length: float = 34.0
@export var segment_depth: float = 24.0
@export var seabed_y: float = -3.6
@export var seabed_z_offset: float = -5.5

var _segments: Array[Node3D] = []
var _marine_snow_mat: ParticleProcessMaterial = null


func _ready() -> void:
	_build_seabed_segments()
	_build_marine_snow()


func _process(delta: float) -> void:
	if not is_inside_tree():
		return

	var step_x: float = float(direction) * scroll_speed * delta
	var half_span: float = segment_length * 1.5

	for seg in _segments:
		seg.position.x += step_x
		if direction > 0 and seg.position.x > half_span:
			seg.position.x -= segment_length * 3.0
		elif direction < 0 and seg.position.x < -half_span:
			seg.position.x += segment_length * 3.0

	if _marine_snow_mat:
		_marine_snow_mat.direction = Vector3(float(direction), 0.08, 0.0)


func _build_seabed_segments() -> void:
	var terrain_mat := StandardMaterial3D.new()
	terrain_mat.albedo_color = Color(0.05, 0.14, 0.19, 1.0)
	terrain_mat.roughness = 0.92
	terrain_mat.metallic = 0.05

	var rock_mat := StandardMaterial3D.new()
	rock_mat.albedo_color = Color(0.03, 0.10, 0.15, 1.0)
	rock_mat.roughness = 0.95

	var shared_terrain_mesh := _create_seamless_dune_mesh()
	var rock_mesh := SphereMesh.new()
	rock_mesh.radius = 1.0
	rock_mesh.height = 1.6
	rock_mesh.radial_segments = 7
	rock_mesh.rings = 3

	var rock_layouts: Array = [
		[Vector3(-11.0, 0.3, -4.5), Vector3(2.2, 1.4, 1.8)],
		[Vector3(-4.5, 0.2, -9.5), Vector3(3.1, 2.0, 2.4)],
		[Vector3(2.5, 0.15, -2.5), Vector3(1.6, 0.9, 1.5)],
		[Vector3(8.5, 0.35, -7.8), Vector3(2.8, 1.8, 2.2)],
		[Vector3(13.5, 0.2, 1.8), Vector3(1.9, 1.1, 1.6)],
		[Vector3(-8.5, 0.15, 3.2), Vector3(2.0, 1.0, 1.5)],
	]

	for i in range(3):
		var seg := Node3D.new()
		seg.name = "SeabedSegment_%d" % i
		seg.position = Vector3((float(i) - 1.0) * segment_length, seabed_y, seabed_z_offset)

		var ground := MeshInstance3D.new()
		ground.mesh = shared_terrain_mesh
		ground.material_override = terrain_mat
		ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		seg.add_child(ground)

		# Place low-poly rock silhouettes with slight per-segment variation.
		for r_idx in range(rock_layouts.size()):
			var entry: Array = rock_layouts[r_idx]
			var rock := MeshInstance3D.new()
			rock.mesh = rock_mesh
			rock.material_override = rock_mat
			rock.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var base_pos: Vector3 = entry[0]
			var base_scale: Vector3 = entry[1]
			var jitter_z: float = sin(float(i * 7 + r_idx * 3)) * 1.1
			rock.position = base_pos + Vector3(0.0, 0.0, jitter_z)
			rock.scale = base_scale * (0.85 + 0.25 * fmod(float(i + r_idx), 2.0))
			rock.rotation.y = float(i * 2 + r_idx) * 0.9
			seg.add_child(rock)

		add_child(seg)
		_segments.append(seg)


func _create_seamless_dune_mesh() -> ArrayMesh:
	# Periodic X-seamless sculpted seabed ridge mesh (left & right edges align cleanly).
	var cols: int = 24
	var rows: int = 14
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var grid: Array[Array] = []
	for z_i in range(rows + 1):
		var row: Array[Vector3] = []
		var v: float = float(z_i) / float(rows)
		var z: float = (v - 0.5) * segment_depth
		for x_i in range(cols + 1):
			var u: float = float(x_i) / float(cols)
			var x: float = (u - 0.5) * segment_length
			# Periodic along u (TAU multiples) so x = -L/2 and x = +L/2 have identical height.
			var h: float = sin(u * TAU * 2.0 + v * 3.2) * 0.55
			h += cos(u * TAU * 3.0 - v * 5.0) * 0.28
			h += sin(v * PI) * 0.35
			# Keep seabed slightly deeper directly beneath the submarine hull.
			var hull_dip: float = exp(-pow((z + seabed_z_offset) * 0.22, 2.0)) * -0.45
			row.append(Vector3(x, h + hull_dip, z))
		grid.append(row)

	for z_i in range(rows):
		for x_i in range(cols):
			var p00: Vector3 = grid[z_i][x_i]
			var p10: Vector3 = grid[z_i][x_i + 1]
			var p01: Vector3 = grid[z_i + 1][x_i]
			var p11: Vector3 = grid[z_i + 1][x_i + 1]

			st.add_vertex(p00)
			st.add_vertex(p10)
			st.add_vertex(p11)

			st.add_vertex(p00)
			st.add_vertex(p11)
			st.add_vertex(p01)

	st.generate_normals()
	return st.commit()


func _build_marine_snow() -> void:
	var snow := GPUParticles3D.new()
	snow.name = "MarineSnow"
	snow.position = Vector3(0.0, -1.2, -3.0)
	snow.amount = 64
	snow.lifetime = 5.5
	snow.preprocess = 3.0
	snow.visibility_aabb = AABB(Vector3(-22.0, -6.0, -14.0), Vector3(44.0, 12.0, 28.0))

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	proc.emission_box_extents = Vector3(16.0, 3.0, 10.0)
	proc.direction = Vector3(float(direction), 0.08, 0.0)
	proc.spread = 12.0
	proc.initial_velocity_min = scroll_speed * 0.75
	proc.initial_velocity_max = scroll_speed * 1.15
	proc.gravity = Vector3.ZERO
	proc.scale_min = 0.5
	proc.scale_max = 1.25
	proc.color = Color(0.62, 0.85, 0.94, 0.35)
	snow.process_material = proc
	_marine_snow_mat = proc

	var mote := SphereMesh.new()
	mote.radius = 0.04
	mote.height = 0.08
	mote.radial_segments = 6
	mote.rings = 3
	var mote_mat := StandardMaterial3D.new()
	mote_mat.albedo_color = Color(0.68, 0.9, 0.98, 0.38)
	mote_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mote.material = mote_mat
	snow.draw_pass_1 = mote

	add_child(snow)
