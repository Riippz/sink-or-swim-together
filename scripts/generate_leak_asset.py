import bpy
import os

out_dir = os.path.abspath(r".\assets\models\props")
os.makedirs(out_dir, exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)

mat_ring = bpy.data.materials.new("LeakRed")
mat_ring.use_nodes = True
bsdf = mat_ring.node_tree.nodes.get("Principled BSDF")
if bsdf:
    bsdf.inputs["Base Color"].default_value = (0.95, 0.15, 0.1, 1.0)
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (0.95, 0.15, 0.1, 1.0)
        bsdf.inputs["Emission Strength"].default_value = 3.0

bpy.ops.mesh.primitive_torus_add(major_radius=0.55, minor_radius=0.09, location=(0, 0, 0.05))
ring = bpy.context.active_object
ring.name = "leak_ring"
ring.data.materials.append(mat_ring)

out_path = os.path.join(out_dir, "leak_patch.blend")
bpy.ops.wm.save_as_mainfile(filepath=out_path)
print("Sparade:", out_path)
