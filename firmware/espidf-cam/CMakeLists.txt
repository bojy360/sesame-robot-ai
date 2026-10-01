cmake_minimum_required(VERSION 3.16)

# The ESP-NOW link protocol is shared with the robot firmware (../espidf).
set(EXTRA_COMPONENT_DIRS ../components)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(sesame_cam)
