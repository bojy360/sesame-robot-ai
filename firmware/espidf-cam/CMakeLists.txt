cmake_minimum_required(VERSION 3.16)

# The ESP-NOW link protocol is shared with the robot firmware (../espidf).
set(EXTRA_COMPONENT_DIRS ../components)

# Firmware version: reported by GET /status and shown in the App, which also
# reads it from an update file before flashing it over the air. Raise it for
# every build handed out.
set(PROJECT_VER "1.0.0")

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(sesame_cam)
