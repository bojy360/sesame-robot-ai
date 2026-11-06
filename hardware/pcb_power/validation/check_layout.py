"""Read-only PCB measurements and a fresh fabrication-export comparison.

Run with KiCad's Python (pcbnew is required). It writes validation evidence,
never saves or alters the source board, schematic, BOM, or production archive.
Distances are geometric observations, not a parasitic or thermal simulation.
"""
import hashlib
import json
import math
from pathlib import Path
import subprocess
import tempfile
import zipfile

import pcbnew

ROOT = Path(__file__).resolve().parents[1]
PCB = ROOT / "kicad/sesame-power-board.kicad_pcb"
ZIP = ROOT / "production/Gerber_Sesame-Power-Board-revB.zip"
OUT = ROOT / "validation/layout"
CLI = "/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli"


def xy(point):
    return [pcbnew.ToMM(point.x) - 100, pcbnew.ToMM(point.y) - 100]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    b = pcbnew.LoadBoard(str(PCB))
    vias = [t for t in b.GetTracks() if t.Type() == pcbnew.PCB_VIA_T]
    gnd_vias = [t for t in vias if t.GetNetname() == "GND"]
    pads = [(fp.GetReference(), p) for fp in b.GetFootprints() for p in fp.Pads()]
    # A plated through-hole pad also connects copper layers.
    gnd_vertical = [("via", xy(v.GetPosition())) for v in gnd_vias]
    gnd_vertical += [(ref + "." + p.GetNumber(), xy(p.GetPosition()))
                     for ref, p in pads if p.GetNetname() == "GND"
                     and len([la for la in p.GetLayerSet().Seq() if b.GetLayerName(la).endswith(".Cu")]) > 1]
    observations = []
    refs = {"U2", "U3", "C4", "C5", "C6", "C8", "C9", "C10", "C13", "C14", "C16", "C17"}
    for ref, p in pads:
        if ref not in refs or p.GetNetname() != "GND":
            continue
        a = xy(p.GetPosition())
        near_vias = sorted((math.dist(a, xy(v.GetPosition())), xy(v.GetPosition()))
                           for v in gnd_vias)
        near_vertical = sorted((math.dist(a, v), name, v) for name, v in gnd_vertical)
        observations.append({"pad": ref + "." + p.GetNumber(), "xy_mm": a,
                             "nearest_gnd_via_distance_mm": near_vias[0][0],
                             "nearest_gnd_via_xy_mm": near_vias[0][1],
                             "nearest_gnd_layer_connection_distance_mm": near_vertical[0][0],
                             "nearest_gnd_layer_connection_name": near_vertical[0][1]})
    sw5 = [{"start_mm": xy(t.GetStart()), "end_mm": xy(t.GetEnd()),
            "width_mm": pcbnew.ToMM(t.GetWidth()), "length_mm": pcbnew.ToMM(t.GetLength())}
           for t in b.GetTracks() if t.Type() != pcbnew.PCB_VIA_T and t.GetNetname() == "SW5"]
    metrics = {"pcb_sha256": hashlib.sha256(PCB.read_bytes()).hexdigest(),
               "kicad_version": pcbnew.GetBuildVersion(),
               "footprint_count": len(b.GetFootprints()),
               "gnd_via_count": len(gnd_vias),
               "ground_connection_distances": sorted(observations, key=lambda x: x["pad"]),
               "SW5_tracks": sw5,
               "scope": "Straight-line geometry only; full copper, parasitics and temperature must be assessed separately."}
    (OUT / "layout_metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
    with tempfile.TemporaryDirectory(prefix="sesame-gerber-check-") as work:
        subprocess.run([CLI, "pcb", "export", "gerbers", "--layers",
                        "F.Cu,In1.Cu,In2.Cu,B.Cu,F.Paste,F.SilkS,B.SilkS,F.Mask,B.Mask,Edge.Cuts",
                        "--subtract-soldermask", "--no-protel-ext", "-o", work + "/", str(PCB)],
                       check=True, stdout=subprocess.DEVNULL)
        subprocess.run([CLI, "pcb", "export", "drill", "--format", "excellon", "--excellon-separate-th",
                        "-o", work + "/", str(PCB)], check=True, stdout=subprocess.DEVNULL)
        checks = []
        with zipfile.ZipFile(ZIP) as z:
            for path in sorted(Path(work).iterdir()):
                if path.suffix not in (".gbr", ".drl"):
                    continue
                def normalize(raw):
                    return "\n".join(line for line in raw.decode().splitlines()
                                     if "CreationDate" not in line and " date " not in line)
                old, new = normalize(z.read(path.name)), normalize(path.read_bytes())
                checks.append({"file": path.name, "geometry_and_attributes_match_ignoring_timestamps": old == new,
                               "normalized_sha256": hashlib.sha256(new.encode()).hexdigest()})
    (OUT / "gerber-comparison.json").write_text(json.dumps(checks, indent=2) + "\n")
    print("PCB layout observations:", len(observations))
    print("Fabrication files matching except timestamps:", sum(c["geometry_and_attributes_match_ignoring_timestamps"] for c in checks), "/", len(checks))
    return 0 if all(c["geometry_and_attributes_match_ignoring_timestamps"] for c in checks) else 1


if __name__ == "__main__":
    raise SystemExit(main())
