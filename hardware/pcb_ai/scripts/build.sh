#!/bin/bash
# 一键重新生成：原理图 -> PCB 摆放 -> 设计规则 -> 自动布线 -> DRC -> 生产文件
set -e
cd "$(dirname "$0")"
KP=/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/3.9/bin/python3
python3 gen_schematic.py
$KP gen_pcb.py 2>&1 | grep -v "wxApp\|assert" || true
python3 setup_project.py
if [ "$1" != "--no-route" ]; then
  $KP route.py 2>&1 | grep -v "wxApp\|assert\|Debug:"
  [ "${PIPESTATUS[0]}" = 0 ] || { echo "布线未完成，停止导出"; exit 1; }
  python3 setup_project.py   # SaveBoard 会重写工程文件，重新写入规则
fi
python3 export_fab.py
