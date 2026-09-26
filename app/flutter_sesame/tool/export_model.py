"""Export the App's articulated 3D robot model from the Blender assembly file.

Usage (Blender 4.2+):
  Blender -b <sesame机器人_原始组件装配.blend> --python tool/export_model.py -- assets/models/sesame_robot.glb [--preview DIR]

Only the active assembly scene is exported. The .blend is not saved.

Geometry
- The assembly was imported from the STEP with a -0.001 scale, which mirrors
  it. The export reflects X back so the model matches the real robot: +Y is
  the front and the R legs are on the +X (right) side.
- Servo meshes are decimated to keep the model around 70k triangles, and
  textures are dropped because the meshes carry no UVs.

Joints
- Each servo's output shaft is found from its mesh: the 4.5-4.9 mm spline at
  the top of the servo along one of the canonical axes. A `Joint_<name>` empty
  is placed at the spline with its local +Z along the shaft.
- Hip (R1 R2 L1 L2): the femur is on the shaft; the femur, the knee servo and
  the foot rotate about the vertical hip shaft.
- Knee (R3 R4 L3 L4): the knee shaft is fixed in the femur while the knee
  servo body is clipped into the foot, so the servo body and foot rotate
  together about the horizontal knee shaft.
- The assembly is in the firmware "stand" pose. A joint at logical angle `a`
  is rotated about its local +Z by `sign * (a - stand)` degrees. `sign` is
  chosen so that the firmware "rest" pose (all 90 degrees) puts every femur
  arm sideways and every foot horizontal pointing outward, matching the
  build guide's angle diagram. Joint name, stand angle and sign are exported
  as glTF extras on the joint node.
"""
import math
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

SERVO_TRIANGLES = 2500
PART_TRIANGLES = 6000
HIPS = ("R1", "R2", "L1", "L2")
KNEE_OF = {"R1": "R3", "R2": "R4", "L1": "L3", "L2": "L4"}
JOINTS = HIPS + tuple(KNEE_OF.values())
# Firmware MotionController::Stand().
STAND = {"R1": 135, "R2": 45, "L1": 45, "L2": 135, "R4": 0, "R3": 180, "L3": 0, "L4": 180}
REST = 90

args = sys.argv[sys.argv.index("--") + 1:]
output = args[0]
preview_dir = args[args.index("--preview") + 1] if "--preview" in args else None
scene = bpy.context.scene
scene_objects = list(scene.objects)

# --- Undo the STEP import mirror. -------------------------------------------
mirror = Matrix.Scale(-1, 4, Vector((1, 0, 0)))
for obj in scene_objects:
    if obj.parent is None:
        obj.matrix_world = mirror @ obj.matrix_world


def center(obj):
    corners = [obj.matrix_world @ Vector(corner) for corner in obj.bound_box]
    return sum(corners, Vector()) / len(corners)


def world_vertices(obj):
    matrix = np.array(obj.matrix_world)
    local = np.array([vertex.co for vertex in obj.data.vertices])
    return local @ matrix[:3, :3].T + matrix[:3, 3]


def mesh_islands(mesh):
    parent = np.arange(len(mesh.vertices))

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    for edge in mesh.edges:
        a, b = find(edge.vertices[0]), find(edge.vertices[1])
        if a != b:
            parent[a] = b
    return np.array([find(i) for i in range(len(parent))])


def servo_shaft(obj):
    """Returns (axis, spline tip in metres) of an SG90 mesh."""
    points = world_vertices(obj) * 1000  # millimetres
    islands = mesh_islands(obj.data)
    ids, counts = np.unique(islands, return_counts=True)
    # The two side labels are identical islands; their offset is the width axis.
    labels = [points[islands == i] for i, c in zip(ids, counts) if c == 3731]
    width = labels[0].mean(0) - labels[1].mean(0)
    main = points[islands == ids[np.argmax(counts)]]
    centered = main - main.mean(0)
    centered -= np.outer(centered @ width, width) / (width @ width)
    length = np.linalg.svd(centered, full_matrices=False)[2][0]
    axis = np.cross(width, length)
    diagonal = math.sqrt(0.5)
    candidates = [np.array(c) for c in
                  [(1, 0, 0), (0, 1, 0), (0, 0, 1), (diagonal, diagonal, 0), (diagonal, -diagonal, 0)]]
    axis = max(candidates, key=lambda c: abs(c @ axis) / np.linalg.norm(axis))
    for direction in (axis, -axis):
        side = np.cross(direction, length)
        depth = points @ direction
        for level in np.unique(np.round(depth, 1))[::-1][:6]:
            layer = points[np.abs(depth - level) < 0.06]
            if len(layer) > 20 and np.ptp(layer @ side) < 5.5 and np.ptp(layer @ length) < 5.5:
                return direction, layer.mean(0) / 1000
    raise RuntimeError(f"no spline found on {obj.name}")


def rotate(vector, axis, degrees):
    return np.array(Matrix.Rotation(math.radians(degrees), 3, Vector(axis)) @ Vector(vector))


parts = {obj.name.split("-")[0]: obj for obj in scene_objects if obj.name.split("-")[0] in JOINTS}
servos = [obj for obj in scene_objects if obj.type == "MESH" and "SG90" in obj.name]
assert len(parts) == 8 and len(servos) == 8, (sorted(parts), len(servos))

# --- Name servos by joint (nearest leg part) with their own material. -------
servo_of = {}
for servo in servos:
    joint = min(parts, key=lambda name: (center(servo) - center(parts[name])).length)
    assert joint not in servo_of, f"{joint} matched twice"
    servo_of[joint] = servo
for joint, servo in servo_of.items():
    material = servo.material_slots[0].material.copy()
    material.name = f"Servo_{joint}"
    # Servo meshes share data; give each its own copy so materials differ.
    servo.data = servo.data.copy()
    servo.data.materials[0] = material
    servo.name = f"Servo_{joint}"

shafts = {joint: servo_shaft(servo_of[joint]) for joint in JOINTS}
body_center = np.array(center(bpy.data.objects["Internal-Frame-v121"]))


def outward(point):
    radial = np.array(point) - body_center
    radial[2] = 0
    return radial / np.linalg.norm(radial)


def farthest(obj, origin):
    points = world_vertices(obj)
    return points[np.argmax(np.linalg.norm(points - origin, axis=1))]


signs = {}
for hip in HIPS:
    axis, pivot = shafts[hip]
    knee_pivot = shafts[KNEE_OF[hip]][1]
    arm = knee_pivot - pivot
    side = np.array([1.0 if pivot[0] > body_center[0] else -1.0, 0, 0])
    # Rest: the femur arm points sideways, away from the body.
    signs[hip] = max((1, -1), key=lambda s: rotate(arm, axis, s * (REST - STAND[hip])) @ side)
for knee in KNEE_OF.values():
    axis, pivot = shafts[knee]
    foot = farthest(parts[knee], pivot) - pivot
    # Rest: the foot is horizontal and points outward.
    signs[knee] = max((1, -1), key=lambda s: rotate(foot, axis, s * (REST - STAND[knee])) @ outward(pivot))


def make_joint(joint, children, parent=None):
    axis, pivot = shafts[joint]
    empty = bpy.data.objects.new(f"Joint_{joint}", None)
    scene.collection.objects.link(empty)
    rotation = Vector((0, 0, 1)).rotation_difference(Vector(axis)).to_matrix().to_4x4()
    empty.matrix_world = Matrix.Translation(Vector(pivot)) @ rotation
    if parent is not None:
        empty.parent = parent
        empty.matrix_parent_inverse = parent.matrix_world.inverted()
    for child in children:
        world = child.matrix_world.copy()
        child.parent = empty
        child.matrix_world = world
    empty["sesame_joint"] = joint
    empty["sesame_stand"] = STAND[joint]
    empty["sesame_sign"] = signs[joint]
    return empty


joints = {}
for hip, knee in KNEE_OF.items():
    joints[hip] = make_joint(hip, [parts[hip]])
    joints[knee] = make_joint(knee, [servo_of[knee], parts[knee]], parent=joints[hip])

for joint in JOINTS:
    axis, pivot = shafts[joint]
    print(f"JOINT {joint} pivot_mm={np.round(pivot * 1000, 2)} axis={np.round(axis, 3)} sign={signs[joint]:+d}")

# --- Decimate and export. -----------------------------------------------------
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
    export_extras=True,
    export_yup=True,
    use_visible=True,
    use_active_scene=True,
)


def pose(angles):
    for joint, empty in joints.items():
        base = empty.get("_base")
        if base is None:
            empty["_base"] = [list(row) for row in empty.matrix_basis]
            base = empty["_base"]
        spin = Matrix.Rotation(math.radians(signs[joint] * (angles[joint] - STAND[joint])), 4, "Z")
        empty.matrix_basis = Matrix([list(row) for row in base]) @ spin


if preview_dir:
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.render.resolution_x = 800
    scene.render.resolution_y = 600
    camera = bpy.data.objects.new("PreviewCamera", bpy.data.cameras.new("PreviewCamera"))
    scene.collection.objects.link(camera)
    scene.camera = camera
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = 0.24
    views = {"top": (Vector((0, 0, 0.5)), (0, 0, 0)),
             "front": (Vector((0, 0.5, 0.04)), (math.radians(90), 0, math.radians(180)))}
    for name, angles in {"stand": STAND, "rest": {j: REST for j in JOINTS}}.items():
        pose(angles)
        for view, (location, rotation) in views.items():
            camera.location = location
            camera.rotation_euler = rotation
            scene.render.filepath = f"{preview_dir}/{name}_{view}.png"
            bpy.ops.render.render(write_still=True)
