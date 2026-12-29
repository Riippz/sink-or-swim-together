import bpy, math, os

out_dir = os.path.abspath(r".\assets\models\characters")
os.makedirs(out_dir, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)

def make_mat(name, color, metallic=0.15, roughness=0.45, emission=None):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (*color, 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
        if emission and "Emission Color" in bsdf.inputs:
            bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
            bsdf.inputs["Emission Strength"].default_value = 1.6
    return mat

mat_suit = make_mat("CrewSuit", (0.22, 0.72, 0.39), 0.1, 0.48)
mat_visor = make_mat("VisorGlass", (0.17, 0.91, 0.96), 0.25, 0.15, (0.17, 0.91, 0.96))
mat_trim = make_mat("GearDark", (0.14, 0.17, 0.21), 0.6, 0.42)
mat_tank = make_mat("TankAmber", (0.95, 0.70, 0.10), 0.35, 0.35)

# Skapa Armature
bpy.ops.object.armature_add(enter_editmode=True, location=(0, 0, 0))
arm_obj = bpy.context.active_object
arm_obj.name = "CrewRig"
eb = arm_obj.data.edit_bones

root = eb[0]
root.name = "Root"
root.head = (0, 0, 0.45)
root.tail = (0, 0, 1.05)

head = eb.new("Head")
head.head = (0, 0, 1.05)
head.tail = (0, 0, 1.55)
head.parent = root

arm_l = eb.new("Arm_L")
arm_l.head = (-0.40, 0, 0.94)
arm_l.tail = (-0.44, -0.25, 0.65)
arm_l.parent = root

arm_r = eb.new("Arm_R")
arm_r.head = (0.40, 0, 0.94)
arm_r.tail = (0.44, -0.25, 0.65)
arm_r.parent = root

foot_l = eb.new("Foot_L")
foot_l.head = (-0.20, 0, 0.46)
foot_l.tail = (-0.20, 0, 0.04)
foot_l.parent = root

foot_r = eb.new("Foot_R")
foot_r.head = (0.20, 0, 0.46)
foot_r.tail = (0.20, 0, 0.04)
foot_r.parent = root

bpy.ops.object.mode_set(mode='OBJECT')

def make_mesh_on_bone(name, bone_name, scale, world_loc, mat, shape="CUBE", subdiv=0, rot_euler=(0,0,0)):
    if shape == "SPHERE":
        bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=16, radius=0.5, location=(0,0,0))
    elif shape == "CYL":
        bpy.ops.mesh.primitive_cylinder_add(vertices=18, radius=0.5, depth=1.0, location=(0,0,0))
    else:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0,0,0))
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = scale
    obj.rotation_euler = rot_euler
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    if subdiv > 0:
        mod = obj.modifiers.new("Subsurf", 'SUBSURF')
        mod.levels = subdiv
        mod.render_levels = subdiv
        bpy.ops.object.modifier_apply(modifier="Subsurf")
    for p in obj.data.polygons:
        p.use_smooth = (shape != "CUBE")
    obj.data.materials.append(mat)

    # Använd Object-parenting till Armature + Vertex/Bone-viktning via Armature modifier
    # så Godot alltid respekterar exakt världskoordinat utan bone-head-offset-buggar.
    obj.location = world_loc
    bpy.ops.object.transform_apply(location=True)
    obj.parent = arm_obj
    mod_arm = obj.modifiers.new("Armature", 'ARMATURE')
    mod_arm.object = arm_obj
    vg = obj.vertex_groups.new(name=bone_name)
    verts = [v.index for v in obj.data.vertices]
    vg.add(verts, 1.0, 'REPLACE')
    return obj

# Bål (z=0.45..1.05 -> center 0.75)
make_mesh_on_bone("Torso", "Root", (0.76, 0.56, 0.62), (0, 0, 0.75), mat_suit, "CUBE")
# Ryggplatta + tankar bakåt (+Y = 0.34..0.46)
make_mesh_on_bone("BackPack", "Root", (0.54, 0.14, 0.44), (0, 0.34, 0.76), mat_trim, "CUBE")
make_mesh_on_bone("Tank_L", "Root", (0.16, 0.16, 0.48), (-0.15, 0.43, 0.78), mat_tank, "CYL")
make_mesh_on_bone("Tank_R", "Root", (0.16, 0.16, 0.48), (0.15, 0.43, 0.78), mat_tank, "CYL")

# Hjälm + visir framåt (-Y)
make_mesh_on_bone("Helmet", "Head", (0.68, 0.68, 0.56), (0, -0.02, 1.32), mat_suit, "SPHERE", 1)
make_mesh_on_bone("Visor", "Head", (0.52, 0.16, 0.22), (0, -0.33, 1.32), mat_visor, "CUBE")

# Armar (möter bålen vid +-0.40)
make_mesh_on_bone("Arm_L", "Arm_L", (0.20, 0.20, 0.44), (-0.46, -0.04, 0.74), mat_trim, "CUBE")
make_mesh_on_bone("Arm_R", "Arm_R", (0.20, 0.20, 0.44), (0.46, -0.04, 0.74), mat_trim, "CUBE")

# Ben (går från z=0.04 ända upp i bålen z=0.54 så inget glapp syns)
make_mesh_on_bone("Leg_L", "Foot_L", (0.24, 0.32, 0.52), (-0.20, -0.02, 0.28), mat_trim, "CUBE")
make_mesh_on_bone("Leg_R", "Foot_R", (0.24, 0.32, 0.52), (0.20, -0.02, 0.28), mat_trim, "CUBE")

def reset_pose():
    for b in arm_obj.pose.bones:
        b.location = (0, 0, 0)
        b.rotation_euler = (0, 0, 0)

def make_action(name, frames, fn):
    act = bpy.data.actions.new(name=name)
    if not arm_obj.animation_data:
        arm_obj.animation_data_create()
    arm_obj.animation_data.action = act
    sc = bpy.context.scene
    sc.frame_start = 1
    sc.frame_end = frames
    for f in range(1, frames + 1):
        sc.frame_set(f)
        t = (f - 1) / frames
        fn(t)
        for pb in arm_obj.pose.bones:
            pb.keyframe_insert(data_path="location", frame=f)
            pb.keyframe_insert(data_path="rotation_euler", frame=f)
    tr = arm_obj.animation_data.nla_tracks.new()
    tr.name = name
    st = tr.strips.new(name, 1, act)
    st.use_sync_length = True

def idle_fn(t):
    reset_pose()
    arm_obj.pose.bones["Root"].location.z = math.sin(t * math.tau) * 0.02

def walk_fn(t):
    reset_pose()
    s = math.sin(t * math.tau)
    arm_obj.pose.bones["Root"].location.z = abs(s) * 0.035
    arm_obj.pose.bones["Foot_L"].rotation_euler.x = s * 0.25
    arm_obj.pose.bones["Foot_R"].rotation_euler.x = -s * 0.25
    arm_obj.pose.bones["Arm_L"].rotation_euler.x = -s * 0.25
    arm_obj.pose.bones["Arm_R"].rotation_euler.x = s * 0.25

def carry_fn(t):
    walk_fn(t)
    arm_obj.pose.bones["Arm_L"].rotation_euler.x = -0.8
    arm_obj.pose.bones["Arm_R"].rotation_euler.x = -0.8

def repair_fn(t):
    reset_pose()
    p = math.sin(t * math.tau * 3.0)
    arm_obj.pose.bones["Arm_L"].rotation_euler.x = -0.6 + p * 0.2
    arm_obj.pose.bones["Arm_R"].rotation_euler.x = -0.6 - p * 0.2
    arm_obj.pose.bones["Root"].rotation_euler.x = -0.08

make_action("idle", 24, idle_fn)
make_action("walk", 16, walk_fn)
make_action("carry_walk", 16, carry_fn)
make_action("repair_hold", 18, repair_fn)
arm_obj.animation_data.action = None

out_path = os.path.join(out_dir, "crew_base.blend")
bpy.ops.wm.save_as_mainfile(filepath=out_path)
print("Klar:", out_path)