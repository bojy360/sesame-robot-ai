#!/bin/bash
# 一键重新生成：封装和符号 -> PCB 摆放 -> 规则 -> 自动布线 + DRC -> 渲染图
set -e
cd "$(dirname "$0")"
KP=/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/3.9/bin/python3
CLI=/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli
B=../kicad/sesame-power-board.kicad_pcb
python3 gen_lib.py
python3 gen_schematic.py
$KP gen_board.py 2>&1 | grep -v "wxApp\|assert" || true
python3 setup_rules.py
$KP route.py 2>&1 | grep -v "wxApp\|assert\|Debug:"
[ "${PIPESTATUS[0]}" = 0 ] || { echo "布线未完成"; exit 1; }
python3 setup_rules.py
rm -rf ../kicad/freerouting
$CLI pcb render -o ../docs/render-top.png --side top --quality high --width 1800 --height 1000 --background opaque $B
$CLI pcb render -o ../docs/render-bottom.png --side bottom --quality high --width 1800 --height 1000 --background opaque $B
$CLI pcb render -o ../docs/render-iso.png --side top --rotate "-40,0,25" --perspective --zoom 0.9 --quality high --width 1800 --height 1200 --background opaque $B
# AIMech 用的元件说明（和图鉴页面一起生成）和通电仿真模型，都从 design.py 和 PCB 生成
$KP gen_parts_guide.py 2>&1 | grep -v "wxApp\|assert" || true
python3 gen_sim_model.py
