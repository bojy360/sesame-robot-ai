cmake_minimum_required(VERSION 3.16)

# The ESP-NOW link protocol is shared with the robot firmware (../espidf).
set(EXTRA_COMPONENT_DIRS ../components)

# Firmware version: reported by GET /status and shown in the App, which also
# reads it from an update file before flashing it over the air. Raise it for
# every build handed out.
set(PROJECT_VER "1.0.6")

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(sesame_cam)

# Also write build/sesame_cam-<version>.bin, the file to pick in the App's
# 固件升级 page, so update files carry their version in the name.
add_custom_command(TARGET app POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
            ${CMAKE_BINARY_DIR}/${CMAKE_PROJECT_NAME}.bin
            ${CMAKE_BINARY_DIR}/${CMAKE_PROJECT_NAME}-${PROJECT_VER}.bin
    COMMENT "Update file: ${CMAKE_PROJECT_NAME}-${PROJECT_VER}.bin"
    VERBATIM)
