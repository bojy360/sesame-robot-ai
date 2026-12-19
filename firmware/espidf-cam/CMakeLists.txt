cmake_minimum_required(VERSION 3.16)

# The ESP-NOW link protocol is shared with the robot firmware (../espidf).
set(EXTRA_COMPONENT_DIRS ../components)

# Firmware version: reported by GET /status and printed at boot.
set(PROJECT_VER "1.0.10")

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(sesame_cam)

