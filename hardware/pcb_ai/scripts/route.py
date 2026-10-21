"""第二步：导出 Specctra DSN -> Freerouting 自动布线 -> 导回 KiCad -> 灌铜。

用 KiCad 自带 Python 运行。需要 Java 和 freerouting.jar（路径见 FREEROUTING 环境变量，
默认 scripts/freerouting.jar；下载：https://github.com/freerouting/freerouting/releases）。
"""
import os
import subprocess
import sys

import pcbnew

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_pcb import add_outer_gnd, stitch_gnd  # noqa: E402
from kicad_common import KICAD_DIR, PROJECT  # noqa: E402
import setup_project  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
JAR = os.environ.get("FREEROUTING", os.path.join(HERE, "freerouting.jar"))
PCB = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
WORK = os.path.join(KICAD_DIR, "freerouting")


def fill(board):
    pcbnew.ZONE_FILLER(board).Fill(board.Zones())


def unconnected_count():
    """用 KiCad 自己的 DRC 数一下还有多少未连接的项目。"""
    rpt = os.path.join(WORK, "drc.json")
    cli = "/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli"
    subprocess.run([cli, "pcb", "drc", "--format", "json", "--schematic-parity",
                    "-o", rpt, PCB], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    import json
    d = json.load(open(rpt))
    errors = [v for v in d.get("violations", []) if v.get("severity") == "error"
              and not v["type"].startswith("silk")]
    return len(d.get("unconnected_items", [])), len(errors)


def attempt():
    dsn = os.path.join(WORK, PROJECT + ".dsn")
    ses = os.path.join(WORK, PROJECT + ".ses")
    board = pcbnew.LoadBoard(PCB)
    fill(board)
    if not pcbnew.ExportSpecctraDSN(board, dsn):
        sys.exit("DSN 导出失败")
    if os.path.exists(ses):
        os.remove(ses)
    passes = os.environ.get("ROUTE_PASSES", "40")
    cmd = ["java", "-jar", JAR, "-de", dsn, "-do", ses, "-mp", passes,
           "--gui.enabled=false", "-l", "en"]
    subprocess.run(cmd, cwd=WORK,  # 日志写到被忽略的 freerouting/ 目录
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    board = pcbnew.LoadBoard(PCB)
    if not os.path.exists(ses) or not pcbnew.ImportSpecctraSES(board, ses):
        return None       # 布线器偶尔会崩溃，跳过这一次
    add_outer_gnd(board)
    fill(board)
    stitch_gnd(board)
    fill(board)
    return board


def main():
    """Freerouting 每次结果略有不同：最多试几次，保留最好的一次，直到 KiCad DRC 没有未连接项和错误。"""
    import shutil
    os.makedirs(WORK, exist_ok=True)
    unrouted = os.path.join(WORK, "unrouted.kicad_pcb")
    best_file = os.path.join(WORK, "best.kicad_pcb")
    shutil.copy(PCB, unrouted)
    tries = int(os.environ.get("ROUTE_TRIES", "6"))
    best = None
    for i in range(1, tries + 1):
        shutil.copy(unrouted, PCB)
        board = attempt()
        if board is None:
            print(f"第 {i} 次布线：布线器出错，跳过", flush=True)
            continue
        pcbnew.SaveBoard(PCB, board)
        setup_project.main()  # SaveBoard 会把工程文件里的规则重置，重新写入
        un, err = unconnected_count()
        print(f"第 {i} 次布线：未连接 {un}，错误 {err}", flush=True)
        if best is None or (err, un) < best:
            best = (err, un)
            shutil.copy(PCB, best_file)
        if un == 0 and err == 0:
            print("routed ->", PCB)
            return
    if best is not None:
        shutil.copy(best_file, PCB)
        setup_project.main()
    sys.exit(f"自动布线没有完全成功（最好一次：错误 {best and best[0]}，未连接 {best and best[1]}），"
             "已保留最好的结果，请在 KiCad 里手动补线")


if __name__ == "__main__":
    main()
