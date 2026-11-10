#!/bin/bash
# 一键重新生成：符号封装 -> 原理图 -> PCB 摆放 -> 规则 -> 自动布线 + DRC
set -e
cd "$(dirname "$0")"
KP=/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/3.9/bin/python3
python3 gen_lib.py
python3 gen_schematic.py
$KP gen_board.py 2>&1 | grep -v "wxApp\|assert" || true
python3 setup_rules.py
if [ "$1" != "--no-route" ]; then
  $KP route.py 2>&1 | grep -v "wxApp\|assert\|Debug:"
  [ "${PIPESTATUS[0]}" = 0 ] || { echo "布线未完成"; exit 1; }
  python3 setup_rules.py
fi
python3 export_fab.py
