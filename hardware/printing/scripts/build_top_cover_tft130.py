#!/usr/bin/env python3
"""Build Top-Cover-No-Ears-TFT130 from Top-Cover-No-Ears-v100 for the 1.3" ST7789 module.

Requires: numpy scipy trimesh manifold3d
Usage:    python3 build_top_cover_tft130.py [--glass-depth 2.1]

Everything below y = SEAM_Y keeps the original frame interface; the front wall and upper shell are
rebuilt because the 39.22 mm module does not fit under the original 55.62 mm roof.
All dimensions are mm, in the shared Sesame assembly coordinates: -X front, +Y up, Z left/right.
"""

import argparse
from pathlib import Path

import numpy as np
import trimesh
from scipy.spatial import HalfspaceIntersection

TOP_COVERS = Path(__file__).resolve().parents[1] / "stl" / "top-covers"
SOURCE_STL = TOP_COVERS / "Top-Cover-No-Ears-v100.stl"
OUTPUT_STL = TOP_COVERS / "Top-Cover-No-Ears-TFT130-v100.stl"

# Screen module, from the supplier drawing (尺寸图.jpg).
PCB_W, PCB_H, PCB_T = 27.78, 39.22, 1.6
GLASS_W, GLASS_H = 26.16, 29.22
GLASS_FROM_PCB_BOTTOM = 5.0
ACTIVE_W = 23.4
ACTIVE_FROM_GLASS_TOP = 1.33
HOLE_INSET = 2.5
HEADER_SPAN = 6 * 2.54

# Fit.
FACE_WALL = 1.5  # wall in front of the glass
PCB_CLEARANCE = 0.2  # per side
GLASS_CLEARANCE = 0.25  # per side
WINDOW_MARGIN = 0.3  # window overlap past the active area, per side
WINDOW_FLARE = 0.9  # extra opening at the outer surface, per side
FPC_RELIEF = 1.0  # room below the glass for the flex bend
PILOT_D, PILOT_DEPTH = 1.7, 2.8  # M2 x 4 self-tapping screw through the 1.6 mm PCB
HEADER_RELIEF = 1.2  # solder joints on the PCB face
REAR_SPACE = 12.0  # kept clear behind the PCB face

# Front face keeps the original tilt.
TILT = np.arctan2(55.62 - 28.18, -3.53 + 13.59)
FACE_N = np.array([-np.sin(TILT), np.cos(TILT), 0.0])
FACE_U = np.array([np.cos(TILT), np.sin(TILT), 0.0])
# Lowest corner of the PCB pocket on the PCB face. Far enough behind x = -13.59 for the lower pilot
# holes to stay blind, and high enough for the PCB back to clear the frame plate at y = 21.97.
POCKET_ORIGIN = np.array([-11.25, 22.83, 0.0])

Z_CENTER = (21.08 - 16.31) / 2
SEAM_Y = 37.63
TAPER_Y, TAPER_HALF_OUT, TAPER_HALF_IN = 37.91, 18.695, 16.66
ROOF_WALL = 1.27


def unit(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


def convex(planes, interior):
    """Convex mesh of the half-spaces n.p <= d, with n normalised here."""
    rows = [[*unit(n), -d / np.linalg.norm(n)] for n, d in planes]
    return trimesh.convex.convex_hull(HalfspaceIntersection(np.array(rows), np.asarray(interior, float)).intersections)


def face_point(u, z, depth):
    """Point at slope distance u from POCKET_ORIGIN, Z, and depth behind the outer front plane."""
    return POCKET_ORIGIN + FACE_U * u + FACE_N * (FACE_DEPTH - depth) + np.array([0, 0, z])


def face_prism(u0, u1, half_w, d0, d1, inset0=0.0, inset1=0.0, corner=0.0):
    """Hull of two face-parallel rectangles; inset grows the outline at each depth."""
    points = []
    for depth, grow in ((d0, inset0), (d1, inset1)):
        a, b, w = u0 - grow, u1 + grow, half_w + grow
        for uu, zz in [(a + corner, -w), (b - corner, -w), (b, -w + corner), (b, w - corner),
                       (b - corner, w), (a + corner, w), (a, w - corner), (a, -w + corner)]:
            points.append(face_point(uu, Z_CENTER + zz, depth))
    return trimesh.convex.convex_hull(np.array(points))


def face_cylinder(u, z, d0, d1, diameter):
    axis = -FACE_N
    cylinder = trimesh.creation.cylinder(radius=diameter / 2, height=d1 - d0, sections=32)
    transform = trimesh.geometry.align_vectors([0, 0, 1], axis)
    transform[:3, 3] = face_point(u, z, (d0 + d1) / 2)
    cylinder.apply_transform(transform)
    return cylinder


def build(glass_depth):
    global FACE_DEPTH
    FACE_DEPTH = FACE_WALL + glass_depth  # PCB face depth behind the outer front plane

    pocket_len = PCB_H + 2 * PCB_CLEARANCE
    pocket_half = PCB_W / 2 + PCB_CLEARANCE
    pcb_bottom = PCB_CLEARANCE
    glass_bottom = pcb_bottom + GLASS_FROM_PCB_BOTTOM
    glass_top = glass_bottom + GLASS_H
    active_top = glass_top - ACTIVE_FROM_GLASS_TOP
    active_bottom = active_top - ACTIVE_W

    front_point = POCKET_ORIGIN + FACE_N * FACE_DEPTH
    front_d = float(FACE_N @ front_point)
    pocket_top = POCKET_ORIGIN + FACE_U * pocket_len
    roof_y = float(pocket_top[1]) + ROOF_WALL + 0.15

    # Taper is relaxed from the original so the upper shell stays wider than the PCB.
    out_slope = (TAPER_HALF_OUT - (pocket_half + ROOF_WALL + 0.25)) / (pocket_top[1] - TAPER_Y)
    in_slope = (TAPER_HALF_IN - (pocket_half + 0.2)) / (pocket_top[1] - SEAM_Y)

    def taper(sign, half0, y0, slope):
        normal = unit([0, slope, sign])
        return normal, float(normal @ np.array([0, y0, Z_CENTER + sign * half0]))

    tp_pos, tp_neg = taper(1, TAPER_HALF_OUT, TAPER_Y, out_slope), taper(-1, TAPER_HALF_OUT, TAPER_Y, out_slope)
    rear_chamfer = (np.array([0.706, 0.709, 0.0]), 77.04)

    def roof_bevel(sign):
        half = TAPER_HALF_OUT - out_slope * (roof_y - 1.22 - TAPER_Y)
        normal = unit([0, 0.797, sign * 0.604])
        return normal, float(normal @ np.array([0, roof_y - 1.22, Z_CENTER + sign * half]))

    def blend(a, b, trim):
        norm = np.linalg.norm(a[0] + b[0])
        return (a[0] + b[0]) / norm, (a[1] + b[1] - trim) / norm

    x_rear = (np.array([1.0, 0, 0]), 65.63)
    outer_planes = [
        (np.array([0, -1.0, 0]), -21.97), (np.array([0, 1.0, 0]), roof_y),
        (np.array([0, 0, 1.0]), 21.08), (np.array([0, 0, -1.0]), 16.31),
        tp_pos, tp_neg, roof_bevel(1), roof_bevel(-1),
        (FACE_N, front_d), (np.array([-1.0, 0, 0]), 13.59),
        (unit(FACE_N + [0, 0, 1]), (front_d + 17.90) / np.sqrt(2)),
        (unit(FACE_N + [0, 0, -1]), (front_d + 13.13) / np.sqrt(2)),
        (unit([-1, 0, 1]), 22.27), (unit([-1, 0, -1]), 18.90),
        x_rear, rear_chamfer,
        (unit([1, 0, 1]), 60.41), (unit([1, 0, -1]), 57.04),
        blend(x_rear, tp_pos, 1.25), blend(x_rear, tp_neg, 1.25),
        blend(rear_chamfer, tp_pos, 1.48), blend(rear_chamfer, tp_neg, 1.48),
    ]
    outer = convex(outer_planes, [25, 30, Z_CENTER])

    inner_planes = [
        (np.array([0, -1.0, 0]), -SEAM_Y + 1.0), (np.array([0, 1.0, 0]), roof_y - ROOF_WALL),
        (np.array([0, 0, 1.0]), 19.04), (np.array([0, 0, -1.0]), 14.28),
        taper(1, TAPER_HALF_IN, SEAM_Y, in_slope), taper(-1, TAPER_HALF_IN, SEAM_Y, in_slope),
        (FACE_N, front_d - 1.0),
        (np.array([1.0, 0, 0]), 64.36), (rear_chamfer[0], rear_chamfer[1] - 1.99),
        (unit([1, 0, 1]), 58.46), (unit([1, 0, -1]), 55.09),
    ]
    inner = convex(inner_planes, [25, 45, Z_CENTER])

    source = max(trimesh.load(SOURCE_STL).split(only_watertight=False), key=lambda body: abs(body.volume))
    plate = lambda y0, y1: trimesh.creation.box(extents=[300, y1 - y0, 300],
                                                transform=trimesh.transformations.translation_matrix([0, (y0 + y1) / 2, 0]))
    lower = trimesh.boolean.intersection([source, plate(0, SEAM_Y), outer], engine="manifold")
    upper = trimesh.boolean.difference([outer, inner], engine="manifold")
    upper = trimesh.boolean.intersection([upper, plate(SEAM_Y - 0.01, 200)], engine="manifold")

    # Solid front slab between the outer plane and the PCB face: seats the glass and takes the screws.
    slab = trimesh.boolean.intersection(
        [face_prism(-30, 60, 40, 0, FACE_DEPTH), outer], engine="manifold")
    body = trimesh.boolean.union([lower, upper, slab], engine="manifold")

    window = face_prism(active_bottom - WINDOW_MARGIN, active_top + WINDOW_MARGIN, ACTIVE_W / 2 + WINDOW_MARGIN,
                        -0.01, FACE_WALL + 0.01, inset0=WINDOW_FLARE, corner=0.5)
    glass = face_prism(glass_bottom - GLASS_CLEARANCE - FPC_RELIEF, glass_top + GLASS_CLEARANCE,
                       GLASS_W / 2 + GLASS_CLEARANCE, FACE_WALL, FACE_DEPTH + 0.01)
    pocket = face_prism(0, pocket_len, pocket_half, FACE_DEPTH, FACE_DEPTH + REAR_SPACE)
    pocket = trimesh.boolean.intersection([pocket, plate(21.97 + 0.01, 200)], engine="manifold")
    header_u = pcb_bottom + PCB_H - HOLE_INSET
    # Runs down into the glass pocket; a separate slot would leave a 0.6 mm rib between them.
    header = face_prism(glass_top, header_u + 1.6, HEADER_SPAN / 2 + 1.6,
                        FACE_DEPTH - HEADER_RELIEF, FACE_DEPTH + 0.01)
    rear_opening = trimesh.convex.convex_hull(np.array([
        [x, y, z] for x, y in ((55.01, 53.35), (64.23, 44.18), (53.01, 51.36), (62.23, 42.19),
                               (57.01, 55.34), (66.23, 46.17))
        for z in (-7.2, 11.97)]))

    cuts = [window, glass, pocket, header, rear_opening]
    hole_half = PCB_W / 2 - HOLE_INSET
    for u in (pcb_bottom + HOLE_INSET, header_u):
        for sign in (-1, 1):
            cuts.append(face_cylinder(u, Z_CENTER + sign * hole_half,
                                      FACE_DEPTH - PILOT_DEPTH, FACE_DEPTH + 0.01, PILOT_D))
    body = trimesh.boolean.difference([body, *cuts], engine="manifold")
    return body, dict(roof_y=roof_y, front_d=front_d, face_depth=FACE_DEPTH, glass_depth=glass_depth,
                      window_u=(active_bottom - WINDOW_MARGIN, active_top + WINDOW_MARGIN),
                      pcb_bottom=pcb_bottom)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--glass-depth", type=float, default=2.1,
                        help="pocket depth from window wall to PCB face: measured glass + tape thickness + 0.2")
    parser.add_argument("--output", type=Path, default=OUTPUT_STL)
    args = parser.parse_args()
    body, info = build(args.glass_depth)
    if not body.is_watertight or body.body_count != 1:
        raise SystemExit(f"bad mesh: watertight={body.is_watertight} bodies={body.body_count}")
    body.export(args.output)
    print(f"{args.output.name}: {len(body.faces)} faces, volume {body.volume:.0f} mm3, "
          f"bounds {np.round(body.bounds, 2).tolist()}, roof y={info['roof_y']:.2f}")


if __name__ == "__main__":
    main()
