"""Export the App's 3D robot model from the Blender assembly file.

Usage (Blender 4.2+):
  Blender -b <sesame机器人_原始组件装配.blend> --python tool/export_model.py -- assets/models/sesame_robot.glb

Only the active assembly scene is exported. Servo meshes (~70k triangles each
in the STEP source) are decimated so the whole model stays around 70k
triangles for mobile WebGL. Textures are dropped because the meshes carry no
UVs; appearance comes from the material base colors. The .blend is not saved.
"""
import sys

import bpy

SERVO_TRIANGLES = 2500
PART_TRIANGLES = 6000

output = sys.argv[sys.argv.index("--") + 1]
for obj in bpy.context.scene.objects:
    if obj.type != "MESH":
        continue
    triangles = sum(len(polygon.vertices) - 2 for polygon in obj.data.polygons)
    target = SERVO_TRIANGLES if obj.name.startswith("CAD_SG90") else PART_TRIANGLES
    if triangles > target:
        obj.modifiers.new("decimate", "DECIMATE").ratio = target / triangles
    obj.animation_data_clear()

bpy.ops.export_scene.gltf(
    filepath=output,
    export_format="GLB",
    export_apply=True,
    export_animations=False,
    export_image_format="NONE",
    export_yup=True,
    use_visible=True,
    use_active_scene=True,
)
