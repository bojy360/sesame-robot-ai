"""Independent rev-B sensitivity checks, using KiCad's ngspice shared library.

Run with Python 3 + numpy; matplotlib is needed only for the PNG. No design files
are modified. Values/connections are checked against KiCad's exported XML netlist.
The MOS models are approximate sensitivity models, NOT vendor-qualified models.
The buck is an ideal soft-start source: no PWM, control-loop, current-limit,
hiccup, thermal or motor model. The reverse-battery tests use behavioral
50/100/409 mA charging states and a separate constant-409 mA stress comparison,
not an IP2326 macromodel.
"""
from pathlib import Path
import ctypes as ct
import csv
import hashlib
import json
import os
import re
import sys
import tempfile
import xml.etree.ElementTree as ET

import numpy as np

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT / "scripts"))
import design

PARTS = {p["ref"]: p for p in design.PARTS}
LIB = os.environ.get("NGSPICE_LIB", "/Applications/KiCad/KiCad.app/Contents/PlugIns/sim/libngspice.0.dylib")
LOG = []
SEND = ct.CFUNCTYPE(ct.c_int, ct.c_char_p, ct.c_int, ct.c_void_p)(lambda s, i, u: LOG.append(s.decode(errors="replace")) or 0)
STATUS = ct.CFUNCTYPE(ct.c_int, ct.c_char_p, ct.c_int, ct.c_void_p)(lambda s, i, u: 0)
EXIT = ct.CFUNCTYPE(ct.c_int, ct.c_int, ct.c_bool, ct.c_bool, ct.c_int, ct.c_void_p)(lambda a, b, c, i, u: 0)
NG = ct.CDLL(LIB)
NG.ngSpice_Init(SEND, STATUS, EXIT, None, None, None, None)
NG.ngSpice_Command.argtypes = [ct.c_char_p]
NG.ngSpice_Command.restype = ct.c_int


def value(ref, factor=1):
    m = re.match(r"([\d.]+)\s*(k|M|nF|uF)?", PARTS[ref]["value"])
    return float(m[1]) * {None: 1, "k": 1e3, "M": 1e6, "nF": 1e-9, "uF": 1e-6}[m[2]] * factor


def check_netlist():
    tree = ET.parse(HERE / "schematic.net.xml")
    exported = {}
    for net in tree.findall("./nets/net"):
        for node in net.findall("node"):
            exported[(node.attrib["ref"], node.attrib["pin"])] = net.attrib["name"].lstrip("/")
    checked = 0
    for p in design.PARTS:
        for pin, net in p["pins"].items():
            if net is not None:
                assert exported.get((p["ref"], pin)) == net, (p["ref"], pin, net, exported.get((p["ref"], pin)))
                checked += 1
    return checked


def command(s):
    rc = NG.ngSpice_Command(s.encode())
    if rc:
        raise RuntimeError((s, rc, LOG[-12:]))


def simulate(name, circuit, vectors):
    (HERE / "circuits").mkdir(exist_ok=True)
    circuit_path = HERE / "circuits" / (name + ".cir")
    circuit_path.write_text(circuit)
    with tempfile.TemporaryDirectory(prefix="sesame-review-") as tmp:
        data_path = Path(tmp) / "out.txt"
        command("destroy all")
        command("remcirc")
        command("source " + str(circuit_path))
        command("run")
        command("set wr_singlescale")
        command("wrdata " + str(data_path) + " " + " ".join(vectors))
        data = np.loadtxt(data_path)
    assert data.ndim == 2 and data.shape[1] == len(vectors) + 1
    assert np.isfinite(data).all()
    return data


def models(vto):
    # Same generic model form as original sim_softstart.py, to isolate the
    # impact of the purchased UMW threshold range versus the AOS range.
    return f""".model QP VDMOS(pchan Vto={vto} Kp=25 Rd=2m Rs=2m Rg=3 Cgs=1.75n Cgdmax=600p Cgdmin=100p A=1 Cjo=330p Is=1e-12 Rb=5m)
.model QN VDMOS(Vto=2.1 Kp=0.3 Rd=1.5 Rs=0.2 Cgs=25p Cgdmax=10p Cgdmin=3p A=1 Cjo=20p)
"""


def servo(name, cap_u, vto, c26=1., c11=1., load_a=0., boot_only=False, restart=False):
    source = "0 0 1m 0 3m 5.1"
    enable = "0 0" if boot_only else "0 0 .1 0 .10001 3.3 .5 3.3 .50001 0"
    stop = .30 if boot_only else 1.80
    if restart:
        source += " .30 5.1 .301 0 .330 0 .332 5.1"
        enable = "0 0 .1 0 .10001 3.3"
        stop = .65
    # A resistor represents a conducting load, not actual MG90S motor control.
    load_r = 5.1 / load_a if load_a else 1000
    net = f"""* {name}; illustrative generic MOS model, ideal buck
{models(vto)}
VB raw 0 PWL({source})
RB raw buck 20m
CBK buck 0 40u
R12 buck gate {value('R12')}
C26 buck gate {value('C26', c26)}
R13 gate q4d {value('R13')}
C11 gate vp {value('C11', c11)}
* Zero-volt source measures only Q3 drain current.
VSENSE vp drain 0
M3 drain gate buck QP
M4 q4d en 0 QN
R14 en 0 {value('R14')}
VEN enr 0 PWL({enable})
REN enr en 1k
C12 vp 0 {value('C12')}
RW vp vl0 40m
VLOAD vl0 vl 0
CL vl cb {cap_u}u
RESR cb 0 50m
RL vp 0 {load_r}
.tran 20u {stop} 0 20u uic
.end
"""
    d = simulate(name, net, ["v(buck)", "v(gate)", "v(vp)", "i(vb)", "i(vsense)", "v(vl)"])
    t, buck, gate, vp, supply, mos, vl = d.T
    # VSENSE current is negative during normal source->drain operation.
    power = np.maximum(0., -(buck - vp) * mos)
    boot = t < .099
    on = (t >= .1) & (t < .5)
    off = t >= .50001
    m = dict(name=name, cap_uF=cap_u, vto_V=vto, C26_factor=c26, C11_factor=c11,
             resistive_load_A_at_5V1=load_a, boot_peak_supply_A=float(max(-supply[boot])),
             boot_peak_Vplus_V=float(max(vp[boot])), boot_Vplus_at_end_V=float(vp[boot][-1]))
    if not boot_only:
        hit = t[on & (vp >= 4.59)]
        low = t[off & (vp <= .51)]
        m.update(on_peak_supply_A=float(max(-supply[on])), on_t90_ms=float((hit[0]-.1)*1000) if len(hit) else None,
                 Vplus_before_off_V=float(vp[on][-1]), off_t10_ms=float((low[0]-.50001)*1000) if len(low) else None,
                 Q3_on_peak_W=float(max(power[on])), Q3_on_energy_J=float(np.trapezoid(power[on], t[on])),
                 Q3_off_peak_W=float(max(power[off])) if np.any(off) else None,
                 Q3_off_energy_J=float(np.trapezoid(power[off], t[off])) if np.any(off) else None)
    if restart:
        win = (t >= .330) & (t < .40)
        m.update(restart_peak_supply_A=float(max(-supply[win])), reverse_supply_peak_A=float(max(supply)))
    return m, d


def reverse_battery(vto=-1.8, reverse=True, charge=True, precharge=True):
    name = f"reverse_{reverse}_charge_{charge}_precharge_{precharge}_vto{abs(vto)}"
    ilim = 90000 / value("R23") if charge else 0
    charging = str(ilim)
    if charge and precharge:
        # Datasheet 2S profile: 50 mA below 3.7 V, 100 mA below 6 V,
        # programmed current above 6 V. Smooth the ideal transitions.
        charging = f"(.05+.05*(1+tanh((v(protected)-3.7)/.02))/2+({ilim}-.1)*(1+tanh((v(protected)-6)/.02))/2)"
    vbat = -7.4 if reverse else 7.4
    net = f"""* {name}; assumed current-limited charger, not IP2326 macro model
{models(vto)}
VBAT batt 0 {vbat}
RBATT batt batf .2
M1 batf gate protected QP
R1 gate 0 {value('R1')}
CP protected 0 20u
BCH 0 protected I={charging}*(1+tanh((8.4-v(protected))/.02))/2
RBLEED protected 0 100Meg
.tran 10u .05 0 10u uic
.end
"""
    d = simulate(name, net, ["v(protected)", "v(batf)", "i(vbat)"])
    voltage, drain, current = d[-1, 1:]
    return dict(name=name, reverse=reverse, assumed_charge=charge, assumed_precharge_profile=precharge, vto_V=vto,
                protected_V=float(voltage), battery_current_A=float(current),
                Q1_dissipation_W=float(max(0., (voltage-drain)*current)))


def main_switch_hotplug(battery=8.4, rise_us=10, vto=-1.8):
    name = f"main_switch_off_hotplug_{battery}V_{rise_us}us_{abs(vto)}Vth"
    net = f"""* {name}; switch wires open, illustrative resistive input load
{models(vto)}
VB raw 0 PWL(0 0 1m 0 {0.001+rise_us/1e6} {battery})
RB raw vbat .15
M2 vsw gate vbat QP
R2 vbat gate {value('R2')}
C1 gate vsw {value('C1')}
* Approximate C2 plus local buck input capacitors; 100 ohm input load.
CIN vsw 0 130u
RLOAD vsw 0 100
.tran 5u .10 0 5u uic
.end
"""
    d = simulate(name, net, ["v(vsw)", "v(gate)", "v(vbat)", "i(vb)"])
    active = d[:, 1] > 3.8
    return dict(name=name, battery_V=battery, rise_us=rise_us, vto_V=vto,
                VSW_peak_V=float(max(d[:, 1])), source_peak_A=float(max(-d[:, 4])),
                time_above_AP63200_min_Vin_ms=float(np.trapezoid(active.astype(float), d[:, 0])*1000)), d


def main():
    n = check_netlist()
    results, waves = [], {}
    # Threshold AOS versus purchased UMW; capacitor tolerances are separately swept.
    for cap in (1000, 2200):
        for vt in (-1.7, -1.3, -1.8, -2.3):
            for c26, c11, suffix in ((1., 1., "nom"), (.8, 1.1, "tol")):
                name = f"boot_{cap}_{abs(vt)}_{suffix}"
                m, d = servo(name, cap, vt, c26, c11, boot_only=True)
                results.append(m)
                if cap == 2200 and (vt == -1.7 and suffix == "nom" or vt == -1.3):
                    waves[name] = d
                print(json.dumps(m), flush=True)
    for vt in (-1.3, -1.8, -2.3):
        for amp in (0., .5, 1.5, 3.):
            name = f"load_{abs(vt)}_{amp}A"
            m, d = servo(name, 2200, vt, load_a=amp)
            results.append(m)
            if vt == -1.8 and amp in (0., 3.):
                waves[name] = d
            print(json.dumps(m), flush=True)
    m, d = servo("uvlo_restart", 2200, -1.8, load_a=.5, restart=True)
    results.append(m)
    waves["uvlo_restart"] = d
    reverse = [reverse_battery(reverse=rev, charge=chg) for rev, chg in ((False, True), (True, False), (True, True))]
    reverse.append(reverse_battery(reverse=True, charge=True, precharge=False))
    for item in reverse:
        print(json.dumps(item), flush=True)
    hotplug = []
    for voltage in (7.4, 8.4):
        for rise in (10, 1000):
            m, d = main_switch_hotplug(voltage, rise)
            hotplug.append(m)
            print(json.dumps(m), flush=True)
    with (HERE / "main-switch-hotplug.csv").open("w") as f:
        writer = csv.writer(f)
        writer.writerow(["time_s", "VSW_V", "Q2_gate_V", "VBAT_V", "source_current_A"])
        writer.writerows(d[::10])
    # Explicit conservative system-power scenarios, no hardware measurement.
    budget = [dict(battery_V=v, logic_5V_A=.5, efficiency=.9,
                   servo_A_available=(3*v*.9-5.06*.5)/5.1,
                   battery_A_if_servo_6A=(5.1*6+5.06*.5)/(.9*v)) for v in (8.4, 7.4, 6.0)]
    hashes = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in
              [ROOT / "scripts/design.py", ROOT / "scripts/sim_softstart.py", ROOT / "bom_lcsc.csv",
               ROOT / "kicad/sesame-power-board.kicad_pcb", ROOT / "kicad/sesame-power-board.kicad_sch",
               ROOT / "production/Gerber_Sesame-Power-Board-revB.zip"]}
    output = dict(netlist_checked_pin_connections=n, design_sha256=hashes,
                  limitations=__doc__, servo=results, reverse_battery_assumption_tests=reverse,
                  main_switch_off_hotplug=hotplug, power_budget=budget)
    (HERE / "simulation-results.json").write_text(json.dumps(output, indent=2, ensure_ascii=False))
    for name, data in waves.items():
        selected = data[::max(1, len(data)//2500)]
        with (HERE / (name + ".csv")).open("w") as f:
            writer = csv.writer(f)
            writer.writerow(["time_s", "buck_V", "gate_V", "servo_V", "source_current_A", "mos_drain_current_A", "load_V"])
            writer.writerows(selected)
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        fig, axes = plt.subplots(1, 3, figsize=(14, 4.5))
        colors = ["#386cb0", "#e58c1e", "#c52f35"]
        for color, (name, label) in zip(colors, [("boot_2200_1.7_nom", "Original threshold -1.7 V"),
                   ("boot_2200_1.3_nom", "UMW minimum -1.3 V"), ("boot_2200_1.3_tol", "UMW min + capacitor tolerance")]):
            d = waves[name]
            axes[0].plot(d[:, 0]*1000, d[:, 3], color=color, label=label)
        axes[0].set(xlim=(0, 30), xlabel="Time (ms)", ylabel="Servo rail V+ (V)", title="Disabled cold start / 2200 uF")
        axes[0].legend(fontsize=8)
        for color, amp in zip(["#386cb0", "#c52f35"], (0., 3.)):
            d = waves[f"load_1.8_{amp}A"]
            axes[1].plot((d[:, 0]-.1)*1000, d[:, 3], color=color, label=f"{amp:g} A resistive load at 5.1 V")
            p = np.maximum(0., -(d[:, 1]-d[:, 3])*d[:, 5])
            axes[2].plot(d[:, 0]*1000, p, color=color, label=f"{amp:g} A load")
        axes[1].set(xlim=(-5, 150), xlabel="Time after enable (ms)", ylabel="Servo rail V+ (V)", title="Enable with load / UMW typical")
        axes[1].legend(fontsize=8)
        axes[2].set(xlim=(80, 1300), xlabel="Time (ms); disable at 500 ms", ylabel="Q3 dissipation (W)", title="MOS linear-mode stress (illustrative)")
        axes[2].legend(fontsize=8)
        for ax in axes:
            ax.grid(alpha=.2)
        fig.suptitle("Rev B sensitivity simulation — generic MOS + ideal buck; not hardware validation", fontsize=11)
        fig.tight_layout()
        fig.savefig(HERE / "simulation-summary.png", dpi=170)
    except ImportError:
        print("matplotlib unavailable; JSON, CSV and circuits saved", flush=True)
    print(f"Checked {n} pin/net associations; {len(results)} servo runs, {len(reverse)} assumed charger scenarios, {len(hotplug)} Q2 hotplug runs")


if __name__ == "__main__":
    main()
