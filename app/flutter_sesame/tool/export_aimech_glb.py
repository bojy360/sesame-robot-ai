#!/usr/bin/env python3
"""Export the exact assembled gimbal + 1.3" TFT robot from AIMech
(/Users/boyu/Documents/AIMech/Sesame小蛛机器人-PCB.aimech) into
app/flutter_sesame/assets/models/sesame_robot_gimbal.glb.

Pure Python 3 standard library (no Blender / numpy required).

Coordinate conversion (AIMech mm, Z-up, +Y-front, +X-right ->
                       glTF metres, Y-up, -Z-front, +X-right):
  gx =  x * 0.001
  gy =  z * 0.001
  gz = -y * 0.001
"""
import base64
import json
import math
import os
import struct
import sys

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
DEFAULT_SRC = "/Users/boyu/Documents/AIMech/Sesame小蛛机器人-PCB.aimech"
DEFAULT_OUT = os.path.join(
    REPO_ROOT, "app", "flutter_sesame", "assets", "models", "sesame_robot_gimbal.glb"
)

# Firmware MotionController::Stand()
STAND = {"R1": 135, "R2": 45, "L1": 45, "L2": 135, "R4": 0, "R3": 180, "L3": 0, "L4": 180}
# Sign mapping around each joint's AIMech axis (verified against Sesame-ESP32 rest pose).
SIGN = {"R1": 1, "R2": 1, "L1": 1, "L2": 1, "R3": -1, "R4": -1, "L3": -1, "L4": -1}


def qrot(q, v):
    qx, qy, qz, qw = q
    vx, vy, vz = v
    tx = 2.0 * (qy * vz - qz * vy)
    ty = 2.0 * (qz * vx - qx * vz)
    tz = 2.0 * (qx * vy - qy * vx)
    return (
        vx + qw * tx + (qy * tz - qz * ty),
        vy + qw * ty + (qz * tx - qx * tz),
        vz + qw * tz + (qx * ty - qy * tx),
    )


def to_gltf_pos(v):
    return (v[0] * 0.001, v[2] * 0.001, -v[1] * 0.001)


def to_gltf_dir(v):
    ln = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if ln < 1e-12:
        return (0.0, 1.0, 0.0)
    return (v[0] / ln, v[2] / ln, -v[1] / ln)


def decode_part_tris_world(part):
    """Returns flat list of world-space triangle vertex tuples (v0, v1, v2) in AIMech mm."""
    pos = part["pose"]["position"]
    rot = part["pose"]["rotation"]
    tris = []
    if "meshIndexed" in part:
        raw = base64.b64decode(part["meshIndexed"])
        nv, ni = struct.unpack_from("<II", raw, 0)
        verts = []
        for i in range(nv):
            vx, vy, vz = struct.unpack_from("<3f", raw, 8 + i * 12)
            rx, ry, rz = qrot(rot, (vx, vy, vz))
            verts.append((rx + pos[0], ry + pos[1], rz + pos[2]))
        base = 8 + nv * 12
        for i in range(0, ni, 3):
            a, b, c = struct.unpack_from("<3I", raw, base + i * 4)
            tris.append((verts[a], verts[b], verts[c]))
    elif "meshData" in part:
        raw = base64.b64decode(part["meshData"])
        nt = struct.unpack_from("<I", raw, 80)[0]
        for i in range(nt):
            d = struct.unpack_from("<12fH", raw, 84 + i * 50)
            v0 = qrot(rot, d[3:6])
            v1 = qrot(rot, d[6:9])
            v2 = qrot(rot, d[9:12])
            tris.append((
                (v0[0] + pos[0], v0[1] + pos[1], v0[2] + pos[2]),
                (v1[0] + pos[0], v1[1] + pos[1], v1[2] + pos[2]),
                (v2[0] + pos[0], v2[1] + pos[1], v2[2] + pos[2]),
            ))
    return tris


DEFAULT_TOP_COVER_STL = os.path.join(
    REPO_ROOT, "hardware", "printing", "stl-v4.1-lite", "上盖.stl"
)
# Align hardware/printing/stl-v4.1-lite/上盖.stl onto AIMech part_2012:
#   x: [-20.19, 20.19] -> [-20.20, 20.19]  (dx = 0)
#   y: [-42.96, 42.96] -> [-44.31, 41.61]  (dy = -1.35)
#   z: [0.00, 39.48]   -> [53.80, 93.28]   (dz = +53.80)
TOP_COVER_OFFSET = (0.0, -1.35, 53.80)


def read_stl_tris_world(path, offset=(0.0, 0.0, 0.0), rot_x_180=False, z_max=0.0):
    ox, oy, oz = offset
    tris = []
    with open(path, "rb") as f:
        f.read(80)
        nt = struct.unpack("<I", f.read(4))[0]
        for _ in range(nt):
            d = struct.unpack("<12fH", f.read(50))
            pts = []
            for k in range(3):
                vx, vy, vz = d[3 + k * 3], d[4 + k * 3], d[5 + k * 3]
                if rot_x_180:
                    vy, vz = -vy, z_max - vz
                pts.append((vx + ox, vy + oy, vz + oz))
            tris.append((pts[0], pts[1], pts[2]))
    return tris


def srgb_to_linear(c):
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def export(src_path, out_path):
    with open(src_path, "r", encoding="utf-8") as f:
        doc = json.load(f)

    parts = {p["id"]: p for p in doc["parts"] if p.get("isVisible", True)}
    joints = {j["id"]: j for j in doc["joints"]}

    blob = bytearray()
    buffer_views = []
    accessors = []
    meshes = []
    materials = []
    mat_cache = {}
    nodes = []

    def get_material(name, rgb, roughness=0.55, metalness=0.05):
        key = (name, round(rgb[0], 3), round(rgb[1], 3), round(rgb[2], 3), roughness, metalness)
        if key in mat_cache:
            return mat_cache[key]
        idx = len(materials)
        materials.append({
            "name": name,
            "pbrMetallicRoughness": {
                "baseColorFactor": [
                    round(srgb_to_linear(rgb[0]), 4),
                    round(srgb_to_linear(rgb[1]), 4),
                    round(srgb_to_linear(rgb[2]), 4),
                    1.0,
                ],
                "metallicFactor": metalness,
                "roughnessFactor": roughness,
            },
        })
        mat_cache[key] = idx
        return idx

    def add_vec3(values, with_minmax=False):
        raw = struct.pack(f"<{len(values)}f", *values)
        while len(blob) % 4 != 0:
            blob.append(0)
        offset = len(blob)
        blob.extend(raw)
        bv_idx = len(buffer_views)
        buffer_views.append({
            "buffer": 0,
            "byteOffset": offset,
            "byteLength": len(raw),
            "target": 34962,
        })
        acc = {
            "bufferView": bv_idx,
            "componentType": 5126,
            "count": len(values) // 3,
            "type": "VEC3",
        }
        if with_minmax:
            xs, ys, zs = values[0::3], values[1::3], values[2::3]
            acc["min"] = [min(xs), min(ys), min(zs)]
            acc["max"] = [max(xs), max(ys), max(zs)]
        acc_idx = len(accessors)
        accessors.append(acc)
        return acc_idx

    def add_indices(indices):
        raw = struct.pack(f"<{len(indices)}I", *indices)
        while len(blob) % 4 != 0:
            blob.append(0)
        offset = len(blob)
        blob.extend(raw)
        bv_idx = len(buffer_views)
        buffer_views.append({
            "buffer": 0,
            "byteOffset": offset,
            "byteLength": len(raw),
            "target": 34963,  # ELEMENT_ARRAY_BUFFER
        })
        acc_idx = len(accessors)
        accessors.append({
            "bufferView": bv_idx,
            "componentType": 5125,  # UNSIGNED_INT
            "count": len(indices),
            "type": "SCALAR",
        })
        return acc_idx

    def add_tris_node(tris, color, extras=None, node_name=None,
                      mat_name=None, roughness=0.55, metalness=0.05):
        vert_map = {}
        positions = []
        indices = []
        for v0, v1, v2 in tris:
            for v in (v0, v1, v2):
                lv = to_gltf_pos(v)
                key = (round(lv[0], 5), round(lv[1], 5), round(lv[2], 5))
                idx = vert_map.get(key)
                if idx is None:
                    idx = len(positions) // 3
                    vert_map[key] = idx
                    positions.extend(lv)
                indices.append(idx)
        mname = mat_name or f"Mat_{node_name}"
        mat_idx = get_material(mname, color, roughness=roughness, metalness=metalness)
        pos_acc = add_vec3(positions, with_minmax=True)
        idx_acc = add_indices(indices)
        mesh_idx = len(meshes)
        meshes.append({
            "name": node_name or "mesh",
            "primitives": [{
                "attributes": {"POSITION": pos_acc},
                "indices": idx_acc,
                "material": mat_idx,
            }],
        })
        node = {"name": node_name or "node", "mesh": mesh_idx}
        if extras:
            node["extras"] = extras
        idx = len(nodes)
        nodes.append(node)
        return idx

    def add_part_node(part_id, origin_world_gltf=(0.0, 0.0, 0.0), extras=None, node_name=None,
                      mat_name=None, roughness=0.55, metalness=0.05, color_override=None):
        p = parts.get(part_id)
        if not p:
            return None
        ox, oy, oz = origin_world_gltf
        tris = decode_part_tris_world(p)
        vert_map = {}
        positions = []
        indices = []
        for v0, v1, v2 in tris:
            for v in (v0, v1, v2):
                g = to_gltf_pos(v)
                lv = (g[0] - ox, g[1] - oy, g[2] - oz)
                key = (round(lv[0], 5), round(lv[1], 5), round(lv[2], 5))
                idx = vert_map.get(key)
                if idx is None:
                    idx = len(positions) // 3
                    vert_map[key] = idx
                    positions.extend(lv)
                indices.append(idx)

        col = color_override if color_override is not None else p.get("color", [0.8, 0.8, 0.8])
        mname = mat_name or f"Mat_{part_id}"
        mat_idx = get_material(mname, col, roughness=roughness, metalness=metalness)
        pos_acc = add_vec3(positions, with_minmax=True)
        idx_acc = add_indices(indices)
        mesh_idx = len(meshes)
        meshes.append({
            "name": node_name or p["name"],
            "primitives": [{
                "attributes": {"POSITION": pos_acc},
                "indices": idx_acc,
                "material": mat_idx,
            }],
        })
        node = {
            "name": node_name or p["name"],
            "mesh": mesh_idx,
        }
        if extras:
            node["extras"] = extras
        idx = len(nodes)
        nodes.append(node)
        return idx

    def make_group(name, world_gltf=(0.0, 0.0, 0.0), parent_world_gltf=(0.0, 0.0, 0.0),
                   children=None, extras=None):
        node = {
            "name": name,
            "translation": [
                world_gltf[0] - parent_world_gltf[0],
                world_gltf[1] - parent_world_gltf[1],
                world_gltf[2] - parent_world_gltf[2],
            ],
        }
        if children:
            node["children"] = [c for c in children if c is not None]
        if extras:
            node["extras"] = extras
        idx = len(nodes)
        nodes.append(node)
        return idx

    ORANGE = [0.95, 0.45, 0.12]
    WHITE = [0.93, 0.93, 0.94]

    root_children = []

    # Static body parts (no gimbal head)
    body_specs = [
        ("part_2", "Bottom-Cover-v4.1", {"source_stl": "Bottom-Cover-v4.1.stl"}, None, 0.55, 0.05, None),
        ("part_1176", "Internal-Frame-v4.1", {"source_stl": "Internal-Frame-v4.1.stl"}, None, 0.65, 0.05, None),
        ("part_1989", "Display_TFT_130", {"source": "Display_TFT_130"}, None, 0.25, 0.10, None),
        # Rear power switch board in white
        ("part_1985", "Power_Switch_Board", None, "Power_Switch_White", 0.45, 0.05, WHITE),
        # Hip servos (fixed inside internal frame)
        ("part_30", "Servo_R1", None, "Servo_R1", 0.50, 0.10, None),
        ("part_33", "Servo_R2", None, "Servo_R2", 0.50, 0.10, None),
        ("part_36", "Servo_L1", None, "Servo_L1", 0.50, 0.10, None),
        ("part_39", "Servo_L2", None, "Servo_L2", 0.50, 0.10, None),
    ]
    for pid, name, extras, mat_name, rough, metal, col_override in body_specs:
        idx = add_part_node(pid, (0, 0, 0), extras=extras, node_name=name,
                            mat_name=mat_name, roughness=rough, metalness=metal,
                            color_override=col_override)
        if idx is not None:
            root_children.append(idx)

    # Top cover directly from hardware/printing/stl-v4.1-lite/上盖.stl.
    # It is exported upside-down for 3D printing (roof at z=0, open rim at z=39.48),
    # so rotate 180° about X to put the roof on top and the TFT opening facing front (+Y).
    top_tris = read_stl_tris_world(
        DEFAULT_TOP_COVER_STL, offset=TOP_COVER_OFFSET, rot_x_180=True, z_max=39.48
    )
    top_idx = add_tris_node(
        top_tris,
        color=ORANGE,
        extras={"source_stl": "Top-Cover-TFT130.stl"},
        node_name="Top-Cover-TFT130",
        mat_name="Top_Cover_Orange",
        roughness=0.50,
        metalness=0.05,
    )
    root_children.append(top_idx)

    # 4 Articulated Legs (Hip -> Knee)
    leg_defs = [
        ("R1", "joint_1178", "part_4", "R3", "joint_15", "part_8", "part_42"),
        ("R2", "joint_1179", "part_5", "R4", "joint_17", "part_9", "part_45"),
        ("L1", "joint_1180", "part_6", "L3", "joint_19", "part_10", "part_48"),
        ("L2", "joint_1181", "part_7", "L4", "joint_21", "part_11", "part_51"),
    ]
    for hip_name, hip_jid, thigh_pid, knee_name, knee_jid, foot_pid, servo_pid in leg_defs:
        hj = joints[hip_jid]
        kj = joints[knee_jid]
        hip_pos = to_gltf_pos(hj["anchor"])
        hip_axis = list(to_gltf_dir(hj["axis"]))
        knee_pos = to_gltf_pos(kj["anchor"])
        knee_axis = list(to_gltf_dir(kj["axis"]))

        foot_node = add_part_node(
            foot_pid, knee_pos,
            extras={"source_stl": f"{knee_name}-v4.1.stl"},
            node_name=f"Shin_{knee_name}",
            roughness=0.50,
        )
        knee_servo_node = add_part_node(
            servo_pid, knee_pos,
            node_name=f"Servo_{knee_name}",
            mat_name=f"Servo_{knee_name}",
            roughness=0.50, metalness=0.10,
        )
        knee_group = make_group(
            f"Joint_{knee_name}",
            world_gltf=knee_pos,
            parent_world_gltf=hip_pos,
            children=[foot_node, knee_servo_node],
            extras={
                "sesame_joint": knee_name,
                "sesame_stand": STAND[knee_name],
                "sesame_sign": SIGN[knee_name],
                "sesame_axis": knee_axis,
            },
        )
        thigh_node = add_part_node(
            thigh_pid, hip_pos,
            extras={"source_stl": f"{hip_name}-v4.1.stl"},
            node_name=f"Thigh_{hip_name}",
            roughness=0.50,
        )
        hip_group = make_group(
            f"Joint_{hip_name}",
            world_gltf=hip_pos,
            parent_world_gltf=(0, 0, 0),
            children=[thigh_node, knee_group],
            extras={
                "sesame_joint": hip_name,
                "sesame_stand": STAND[hip_name],
                "sesame_sign": SIGN[hip_name],
                "sesame_axis": hip_axis,
            },
        )
        root_children.append(hip_group)

    gltf = {
        "asset": {"version": "2.0", "generator": "sesame export_aimech_glb.py"},
        "scene": 0,
        "scenes": [{"nodes": root_children}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": len(blob)}],
    }

    json_bytes = json.dumps(gltf, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    while len(json_bytes) % 4 != 0:
        json_bytes += b" "
    while len(blob) % 4 != 0:
        blob.append(0)

    total_len = 12 + 8 + len(json_bytes) + 8 + len(blob)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total_len))
        f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
        f.write(json_bytes)
        f.write(struct.pack("<II", len(blob), 0x004E4942))
        f.write(blob)

    print(f"Exported {out_path} ({total_len / (1024 * 1024):.2f} MB, {len(nodes)} nodes, {len(meshes)} meshes)")


if __name__ == "__main__":
    src = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_SRC
    out = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_OUT
    export(src, out)
