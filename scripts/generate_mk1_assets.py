import bpy
import os
import math

OUT_SUB = os.path.abspath(r".\assets\models\submarines")
OUT_STATIONS = os.path.abspath(r".\assets\models\stations")
OUT_PROPS = os.path.abspath(r".\assets\models\props")

for d in (OUT_SUB, OUT_STATIONS, OUT_PROPS):
    os.makedirs(d, exist_ok=True)

def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)

def make_mat(name, color, metallic=0.2, roughness=0.5, emission=None):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (*color, 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
        if emission and "Emission Color" in bsdf.inputs:
            bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
            bsdf.inputs["Emission Strength"].default_value = 2.0
    return mat

def add_box(name, size, loc, mat):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(scale=True)
    obj.data.materials.append(mat)
    return obj

def add_cyl(name, radius, depth, loc, rot, mat, verts=16):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth, location=loc, rotation=rot)
    obj = bpy.context.active_object
    obj.name = name
    obj.data.materials.append(mat)
    return obj

def save_blend(folder, filename):
    path = os.path.join(folder, filename)
    bpy.ops.wm.save_as_mainfile(filepath=path)
    print("Sparade:", path)

# 1. MK-1 Skrov (14x6m, låga väggar för top-down kamera + skiljevägg med dörr)
reset_scene()
m_floor = make_mat("DeckSteel", (0.18, 0.22, 0.26), metallic=0.4, roughness=0.6)
m_wall = make_mat("HullYellow", (0.78, 0.58, 0.12), metallic=0.25, roughness=0.45)
m_dark = make_mat("TrimDark", (0.1, 0.12, 0.14), metallic=0.6, roughness=0.4)

add_box("deck_floor-col", (14.0, 6.0, 0.4), (0, 0, -0.2), m_floor)
# Ytterväggar (låga framtill/baktill för sikt, högre sidor)
add_box("wall_north-col", (14.0, 0.4, 1.4), (0, 2.8, 0.7), m_wall)
add_box("wall_south-col", (14.0, 0.4, 0.6), (0, -2.8, 0.3), m_wall)
add_box("wall_west_bow-col", (0.4, 6.0, 1.4), (-6.8, 0, 0.7), m_wall)
add_box("wall_east_stern-col", (0.4, 6.0, 1.4), (6.8, 0, 0.7), m_wall)
# Skiljevägg i mitten (x=1.5) med 2.2m dörröppning i mitten
add_box("bulkhead_top-col", (0.35, 1.9, 1.3), (1.5, 1.85, 0.65), m_dark)
add_box("bulkhead_bot-col", (0.35, 1.9, 1.3), (1.5, -1.85, 0.65), m_dark)
save_blend(OUT_SUB, "sub_mk1_hull.blend")

# 2. Torpedrör
reset_scene()
m_metal = make_mat("TubeSteel", (0.28, 0.31, 0.35), metallic=0.7, roughness=0.35)
m_orange = make_mat("AccentOrange", (0.9, 0.35, 0.08), metallic=0.2, roughness=0.4)
add_box("tube_base-col", (1.2, 1.0, 0.6), (0, 0, 0.3), m_metal)
add_cyl("tube_barrel", 0.38, 1.8, (-0.3, 0, 0.85), (0, math.pi/2, 0), m_metal, 20)
add_cyl("tube_ring", 0.43, 0.18, (-1.15, 0, 0.85), (0, math.pi/2, 0), m_orange, 20)
save_blend(OUT_STATIONS, "torpedo_tube.blend")

# 3. Ammunitionslåda
reset_scene()
m_crate = make_mat("AmmoYellow", (0.85, 0.62, 0.1), metallic=0.15, roughness=0.5)
m_stripe = make_mat("AmmoDark", (0.14, 0.14, 0.14), metallic=0.3, roughness=0.5)
add_box("ammo_crate-col", (1.2, 0.9, 0.7), (0, 0, 0.35), m_crate)
add_box("ammo_lid", (1.26, 0.96, 0.14), (0, 0, 0.72), m_stripe)
save_blend(OUT_STATIONS, "ammo_crate.blend")

# 4. Styrkonsol (Helm)
reset_scene()
m_console = make_mat("ConsoleBody", (0.22, 0.25, 0.30), metallic=0.5, roughness=0.4)
m_brass = make_mat("HelmBrass", (0.78, 0.58, 0.18), metallic=0.85, roughness=0.3)
m_screen = make_mat("ScreenCyan", (0.1, 0.75, 0.9), metallic=0.0, roughness=0.2, emission=(0.1, 0.75, 0.9))
add_box("helm_base-col", (1.1, 0.8, 0.9), (0, 0, 0.45), m_console)
add_box("helm_screen", (0.7, 0.08, 0.35), (0, 0.25, 1.05), m_screen)
add_cyl("helm_wheel", 0.32, 0.08, (0, -0.45, 0.85), (math.pi/2, 0, 0), m_brass, 12)
save_blend(OUT_STATIONS, "helm_console.blend")

# 5. Sonarkonsol
reset_scene()
m_body = make_mat("SonarBody", (0.2, 0.26, 0.24), metallic=0.45, roughness=0.45)
m_radar = make_mat("SonarGreen", (0.12, 0.9, 0.35), metallic=0.0, roughness=0.2, emission=(0.12, 0.9, 0.35))
add_box("sonar_base-col", (1.0, 0.9, 1.0), (0, 0, 0.5), m_body)
add_cyl("sonar_screen", 0.38, 0.06, (0, 0.0, 1.03), (0.35, 0, 0), m_radar, 24)
save_blend(OUT_STATIONS, "sonar_console.blend")

# 6. Reaktor / Motor
reset_scene()
m_reac = make_mat("ReactorMetal", (0.22, 0.22, 0.26), metallic=0.75, roughness=0.35)
m_core = make_mat("CoreGlow", (0.2, 0.85, 1.0), metallic=0.0, roughness=0.1, emission=(0.2, 0.85, 1.0))
add_box("reactor_base-col", (1.4, 1.4, 0.4), (0, 0, 0.2), m_reac)
add_cyl("reactor_core", 0.42, 1.1, (0, 0, 0.95), (0, 0, 0), m_core, 16)
add_box("reactor_cap", (1.3, 1.3, 0.25), (0, 0, 1.55), m_reac)
save_blend(OUT_STATIONS, "reactor_core.blend")

# 7. Torped (item att bära i CarrySlot)
reset_scene()
m_torp = make_mat("TorpBody", (0.85, 0.22, 0.12), metallic=0.4, roughness=0.35)
m_nose = make_mat("TorpTip", (0.95, 0.78, 0.15), metallic=0.5, roughness=0.3)
add_cyl("torpedo_body", 0.16, 0.9, (0, 0, 0), (0, math.pi/2, 0), m_torp, 14)
add_cyl("torpedo_tip", 0.15, 0.22, (-0.55, 0, 0), (0, math.pi/2, 0), m_nose, 14)
save_blend(OUT_PROPS, "torpedo_item.blend")

print("KLART! Alla MK-1 assets har skapats.")
