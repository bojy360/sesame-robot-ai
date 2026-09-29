#!/bin/sh
# Copies the App's robot model into the cockpit project. Run after the model
# is re-exported (app/flutter_sesame/tool/export_model.py).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
cp "$here/../../../app/flutter_sesame/assets/models/sesame_robot.glb" "$here/../models/sesame_robot.glb"
echo "copied sesame_robot.glb"
