import bpy, math, os

out_dir = os.path.abspath(r".\assets\models\submarines")
os.makedirs(out_dir, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)

def make_mat(name, color, metallic=0.25, roughness=0.45, emission=None, em_str=2.5):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (*color, 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
        if emission and "Emission Color" in bsdf.inputs:
            bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
            bsdf.inputs["Emission Strength"].default_value = em_str
    return mat

m_dark = make_mat("PropDarkSteel", (0.11, 0.13, 0.16), metallic=0.7, roughness=0.4)
m_pipe = make_mat("PipeCopper", (0.62, 0.34, 0.16), metallic=0.75, roughness=0.35)
m_valve = make_mat("ValveRed", (0.85, 0.16, 0.12), metallic=0.3, roughness=0.4)
m_hazard = make_mat("HazardYellow", (0.95, 0.72, 0.08), metallic=0.1, roughness=0.5)
m_grate = make_mat("DeckGrate", (0.14, 0.17, 0.21), metallic=0.55, roughness=0.55)
m_warn = make_mat("WarnLightRed", (1.0, 0.12, 0.08), metallic=0.0, roughness=0.15, emission=(1.0, 0.12, 0.08), em_str=4.5)
m_cool = make_mat("LampCyan", (0.18, 0.85, 1.0), metallic=0.0, roughness=0.2, emission=(0.18, 0.85, 1.0), em_str=2.2)

def add_box(name, size, loc, mat, rot=(0,0,0)):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(scale=True)
    obj.data.materials.append(mat)
    return obj

def add_cyl(name, r, d, loc, rot, mat, verts=16):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=d, location=loc, rotation=rot)
    obj = bpy.context.active_object
    obj.name = name
    obj.data.materials.append(mat)
    return obj

# 1. Golvgaller (ligger precis ovanpå deck_floor z=0.015 utan kollision)
add_box("grate_bow", (3.6, 2.2, 0.03), (-2.6, 0.0, 0.015), m_grate)
add_box("grate_stern", (2.8, 2.2, 0.03), (3.8, 0.0, 0.015), m_grate)

# 2. Gula varningsränder i dörröppningen (flaskhalsen vid x=1.5)
for i in range(-1, 2):
    add_box(f"hazard_strip_{i}", (0.16, 0.55, 0.025), (1.5, i * 0.72, 0.018), m_hazard)

# 3. Förstärkningsribbor längs norra väggen (y=2.56)
for x in (-5.0, -2.5, 0.0, 3.8, 5.8):
    add_box(f"rib_north_{x}", (0.28, 0.22, 1.35), (x, 2.52, 0.68), m_dark)

# 4. Rörledning & ventiler längs norra väggen
add_cyl("pipe_main", 0.09, 11.4, (-0.4, 2.46, 1.15), (0, math.pi/2, 0), m_pipe, 14)
add_cyl("pipe_sec", 0.06, 9.2, (0.2, 2.46, 0.88), (0, math.pi/2, 0), m_dark, 12)
for vx in (-3.2, 0.5, 3.2):
    add_cyl(f"valve_wheel_{vx}", 0.17, 0.05, (vx, 2.34, 1.15), (math.pi/2, 0, 0), m_valve, 12)

# 5. Varningsljus / Nödlampor på väggarna (röd i aktern & fören, cyan över mitten)
for name, x, y, z, mat in (
    ("warn_bow", -6.45, 0.0, 1.25, m_warn),
    ("warn_stern", 6.45, 0.0, 1.25, m_warn),
    ("warn_bulkhead", 1.5, 2.55, 1.48, m_warn),
    ("lamp_mid", -1.2, 2.55, 1.42, m_cool),
):
    add_box(f"{name}_mount", (0.24, 0.16, 0.24), (x, y, z - 0.12), m_dark)
    add_cyl(f"{name}_bulb", 0.11, 0.18, (x, y, z), (0, 0, 0), mat, 14)

out_path = os.path.join(out_dir, "sub_mk1_props.blend")
bpy.ops.wm.save_as_mainfile(filepath=out_path)
print("Sparade MK-1 props:", out_path)