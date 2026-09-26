#!/bin/sh
# Builds the host motion recorder from the firmware's motion_controller.cpp and
# writes the App's motion timelines. Run from anywhere; needs a C++20 compiler.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
main="$here/../../main"
out="${1:-$here/../../../../app/flutter_sesame/assets/motions/motions.json}"
build="$here/build"
mkdir -p "$build" "$(dirname "$out")"
"${CXX:-c++}" -std=c++20 -O1 -Wall -Wextra -I "$here/stubs" -I "$main" \
    "$here/motion_timeline.cpp" "$main/motion_controller.cpp" -o "$build/motion_timeline"
"$build/motion_timeline" > "$out"
echo "wrote $out"
