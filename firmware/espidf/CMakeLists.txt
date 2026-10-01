cmake_minimum_required(VERSION 3.16)

# Shared with the ESP32-CAM camera firmware (../espidf-cam).
set(EXTRA_COMPONENT_DIRS ../components)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(sesame_robot)
