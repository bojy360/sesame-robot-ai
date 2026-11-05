"""用 KiCad 自带的 ngspice 仿真舵机缓启动，元件值直接读 design.py。用系统 python3 运行。

降压芯片简化成 2ms 软启动的斜坡电压源，不含 PWM 和过流保护；AO4407A、2N7002 是按手册参数搭的简化模型。
所以结果用来检查电路逻辑和电流量级，不能代替实测。开机峰值超过 1A 时退出码为 1。
"""
import ctypes as C
import os
import re
import sys
import tempfile

import design

LIB = "/Applications/KiCad/KiCad.app/Contents/PlugIns/sim/libngspice.0.dylib"
OUT = tempfile.mkdtemp(prefix="softstart")
PARTS = {p["ref"]: p["value"] for p in design.PARTS}


def val(ref, scale=1.0):
    m = re.match(r"([\d.]+)\s*(k|M|nF|uF)?", PARTS[ref])
    return "%g%s" % (float(m.group(1)) * scale, {"k": "k", "M": "Meg", "nF": "n", "uF": "u", None: ""}[m.group(2)])


log = []
PRINT = C.CFUNCTYPE(C.c_int, C.c_char_p, C.c_int, C.c_void_p)(lambda s, i, u: log.append(s.decode(errors="ignore")) or 0)
STAT = C.CFUNCTYPE(C.c_int, C.c_char_p, C.c_int, C.c_void_p)(lambda s, i, u: 0)
EXIT = C.CFUNCTYPE(C.c_int, C.c_int, C.c_bool, C.c_bool, C.c_int, C.c_void_p)(lambda a, b, c, i, u: 0)
ng = C.CDLL(LIB)
ng.ngSpice_Init(PRINT, STAT, EXIT, None, None, None, None)


def cmd(s):
    ng.ngSpice_Command(s.encode())


NET = """* servo soft start
.model QP VDMOS(pchan Vto={vto} Kp=25 Rd=2m Rs=2m Rg=3 Cgs=1.75n Cgdmax=600p Cgdmin=100p A=1 Cjo=330p Is=1e-12 Rb=5m)
.model QN VDMOS(Vto=2.1 Kp=0.3 Rd=1.5 Rs=0.2 Cgs=25p Cgdmax=10p Cgdmin=3p A=1 Cjo=20p)
VB bsrc 0 PWL(0 0 1m 0 3m 5.1)
RB bsrc buck 20m
CBK buck 0 40u
R12 buck gate {r12}
C26 buck gate {c26}
R13 gate q4d {r13}
C11 gate vp {c11}
M3 vp gate buck QP
M4 q4d en 0 QN
R14 en 0 {r14}
VEN enr 0 PWL({en})
REN enr en 1k
C12 vp 0 {c12}
RW vp vl0 40m
VRW vl0 vl 0
CL vl cb {cl}
RESR cb 0 50m
RL vp 0 1k
.tran 20u {tstop} uic
.end
"""


def sim(cl, vto, en, tstop, c26_scale=1.0, c11_scale=1.0):
    net = NET.format(vto=vto, r12=val("R12"), c26=val("C26", c26_scale), r13=val("R13"), c11=val("C11", c11_scale),
                     r14=val("R14"), c12=val("C12"), cl=cl, en=en, tstop=tstop)
    path = os.path.join(OUT, "x.cir")
    open(path, "w").write(net)
    res = os.path.join(OUT, "x.txt")
    if os.path.exists(res):
        os.remove(res)
    cmd("destroy all")
    cmd("remcirc")
    cmd("source " + path)
    cmd("run")
    cmd("set wr_singlescale")
    cmd("wrdata %s v(buck) v(gate) v(vp) i(vb) i(vrw)" % res)
    if not os.path.exists(res):
        print("".join(log[-20:]))
        sys.exit(2)
    return [[float(x) for x in ln.split()] for ln in open(res) if ln.strip()[:1] not in ("", "I")]


def peak(rows, a, b):
    return max(-r[4] for r in rows if a <= r[0] < b)


def main():
    print("R12=%s C26=%s R13=%s C11=%s R14=%s C12=%s" % tuple(val(r) for r in ("R12", "C26", "R13", "C11", "R14", "C12")))
    worst = 0.0
    print("\n开机 1 秒后固件打开，再 1.5 秒后关断（降压峰值单位 A）")
    print("%-7s %-6s %-9s %-8s %-9s %-9s %-9s" % ("大电容", "Vth", "开机峰值", "开机V+", "打开峰值", "到90%ms", "关断ms"))
    for cl in ("470u", "1000u", "2200u", "4700u"):
        for vto in (-1.7, -2.3, -3.0):
            r = sim(cl, vto, "0 0 1 0 1.00001 3.3 2.5 3.3 2.50001 0", 4.0)
            boot = [x for x in r if x[0] < 0.999]
            on = [x for x in r if 1.0 <= x[0] < 2.5]
            off = [x for x in r if x[0] >= 2.5]
            t90 = next(x[0] - 1.0 for x in on if x[3] > 4.59)
            toff = next((x[0] - 2.5 for x in off if x[1] - x[2] < abs(vto)), None)
            worst = max(worst, peak(r, 0, 0.999))
            print("%-7s %-6s %-9.2f %-8.2f %-9.2f %-9.1f %-9s" % (
                cl, vto, peak(r, 0, 0.999), boot[-1][3], peak(r, 1.0, 2.5), t90 * 1e3, "%.0f" % (toff * 1e3) if toff else ">1500"))
    print("\n误差情况：C26 -20%、C11 +10%，Vth -1.7V")
    for cl in ("1000u", "2200u"):
        r = sim(cl, -1.7, "0 0 1 0 1.00001 3.3", 1.5, 0.8, 1.1)
        worst = max(worst, peak(r, 0, 0.999))
        print("%-7s 开机峰值 %.2fA  打开峰值 %.2fA" % (cl, peak(r, 0, 0.999), peak(r, 1.0, 1.5)))
    print("\nJP1 短接：SERVO_EN 跟逻辑 5V 在 3~8ms 上升到 3.4V，Vth -2.3V")
    for cl in ("1000u", "2200u"):
        r = sim(cl, -2.3, "0 0 3m 0 8m 3.4", 0.5)
        print("%-7s 降压峰值 %.2fA  V+ 末值 %.2fV" % (cl, peak(r, 0, 0.5), r[-1][3]))
    print("\n开机最大峰值 %.2fA" % worst)
    return 1 if worst > 1.0 else 0


if __name__ == "__main__":
    sys.exit(main())
