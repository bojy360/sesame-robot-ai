cmake_minimum_required(VERSION 3.16)

# The ESP-NOW link protocol is shared with the robot firmware (../espidf).
set(EXTRA_COMPONENT_DIRS ../components)

# Shared local pairing key so main board and ESP32-CAM never diverge.
if(EXISTS "${CMAKE_CURRENT_LIST_DIR}/../camlink.defaults")
    list(APPEND SDKCONFIG_DEFAULTS "${CMAKE_CURRENT_LIST_DIR}/sdkconfig.defaults")
    if(EXISTS "${CMAKE_CURRENT_LIST_DIR}/sdkconfig.defaults.${IDF_TARGET}")
        list(APPEND SDKCONFIG_DEFAULTS "${CMAKE_CURRENT_LIST_DIR}/sdkconfig.defaults.${IDF_TARGET}")
    endif()
    list(APPEND SDKCONFIG_DEFAULTS "${CMAKE_CURRENT_LIST_DIR}/../camlink.defaults")
endif()

# Firmware version: reported by GET /status and printed at boot.
set(PROJECT_VER "1.0.10")

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(sesame_cam)

