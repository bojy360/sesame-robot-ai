#!/bin/bash
# 一键重新生成：符号封装 -> 原理图 -> PCB 摆放 -> 规则 -> 自动布线 + DRC
set -e
cd "$(dirname "$0")"
# 板子之后的改动（丝印、U6 换脚和不贴、删缝合过孔等）只在 kicad/ 的 KiCad 文件里，重新生成会全部覆盖。
if [ "$1" != "--force" ]; then
  echo "kicad/ 里的 KiCad 工程才是现在的设计，重新生成会覆盖之后在 KiCad 里做的改动，见 ../README.md 的“改设计”。"
  echo "确定要从脚本重新生成：$0 --force [--no-route]"
  exit 1
fi
shift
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
