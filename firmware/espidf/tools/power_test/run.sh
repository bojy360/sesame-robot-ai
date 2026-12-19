#!/bin/sh
# Builds and runs the host test for main/battery_estimator.cpp. Needs a C++17
# compiler.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
main="$here/../../main"
build="$here/build"
mkdir -p "$build"
"${CXX:-c++}" -std=c++17 -O1 -Wall -Wextra -Werror -I "$main" \
    "$here/power_test.cpp" "$main/battery_estimator.cpp" -o "$build/power_test"
"$build/power_test"
