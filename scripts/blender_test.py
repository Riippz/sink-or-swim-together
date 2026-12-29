import bpy
import os

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.mesh.primitive_cube_add(size=2, location=(0, 0, 1))
cube = bpy.context.active_object
cube.name = "test_cube-col"

out_path = os.path.abspath(r".\assets\models\props\test_cube.blend")
bpy.ops.wm.save_as_mainfile(filepath=out_path)
print("Sparade testfil till:", out_path)
