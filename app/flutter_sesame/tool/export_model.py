"""Export the App's 3D robot model from the Blender assembly file.

Usage (Blender 4.2+):
  Blender -b <sesame机器人_原始组件装配.blend> --python tool/export_model.py -- assets/models/sesame_robot.glb

Only the active assembly scene is exported. Servo meshes (~70k triangles each
in the STEP source) are decimated so the whole model stays around 70k
triangles for mobile WebGL. Textures are dropped because the meshes carry no
UVs; appearance comes from the material base colors. The .blend is not saved.

Each servo is renamed `Servo_<joint>` and given its own material of the same
name so the App can color it by self-test result. A servo's joint is the leg
part (R1-v117 ... L4-v117) closest to it: hip servos sit next to R1/R2/L1/L2
and knee servos next to R3/R4/L3/L4, matching the firmware joint names.
"""
import sys

import bpy
from mathutils import Vector

SERVO_TRIANGLES = 2500
PART_TRIANGLES = 6000
JOINTS = ("R1", "R2", "L1", "L2", "R3", "R4", "L3", "L4")

output = sys.argv[sys.argv.index("--") + 1]
scene_objects = list(bpy.context.scene.objects)


def center(obj):
    corners = [obj.matrix_world @ Vector(corner) for corner in obj.bound_box]
    return sum(corners, Vector()) / len(corners)


parts = {
    obj.name.split("-")[0]: center(obj)
    for obj in scene_objects
    if obj.name.split("-")[0] in JOINTS
}
servos = [obj for obj in scene_objects if obj.type == "MESH" and "SG90" in obj.name]
assert len(parts) == 8 and len(servos) == 8, (sorted(parts), len(servos))
assigned = {}
for servo in servos:
    joint = min(parts, key=lambda name: (center(servo) - parts[name]).length)
    assert joint not in assigned, f"{joint} matched twice"
    assigned[joint] = servo
for joint, servo in assigned.items():
    material = servo.material_slots[0].material.copy()
    material.name = f"Servo_{joint}"
    # Servo meshes share data; give each its own copy so materials differ.
    servo.data = servo.data.copy()
    servo.data.materials[0] = material
    servo.name = f"Servo_{joint}"

for obj in scene_objects:
    if obj.type != "MESH":
        continue
    triangles = sum(len(polygon.vertices) - 2 for polygon in obj.data.polygons)
    target = SERVO_TRIANGLES if obj.name.startswith("Servo_") else PART_TRIANGLES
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
