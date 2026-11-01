cmake_minimum_required(VERSION 3.16)

# Hardware switches. Edit the defaults here, or override them on the command
# line, e.g. `idf.py -DSESAME_BOARD=n16r8 -DSESAME_DISPLAY=ssd1306 build`.
# Run `idf.py fullclean` after switching the board.
#
# SESAME_BOARD   n16r8     ESP32-S3 N16R8 carrier (16 MB flash, 8 MB octal PSRAM)
#                supermini ESP32-S3 SuperMini (ESP32-S3FH4R2: 4 MB flash, 2 MB quad PSRAM)
# SESAME_DISPLAY ssd1306   0.96-inch 128x64 SSD1306 OLED, seven-pin 4SPI
#                st7789    1.3-inch 240x240 ST7789 IPS TFT, seven-pin SPI without CS
if(NOT SESAME_BOARD)
    set(SESAME_BOARD supermini)
endif()
if(NOT SESAME_DISPLAY)
    set(SESAME_DISPLAY st7789)
endif()

if(NOT SESAME_BOARD MATCHES "^(n16r8|supermini)$")
    message(FATAL_ERROR "SESAME_BOARD must be n16r8 or supermini, not '${SESAME_BOARD}'")
endif()
if(NOT SESAME_DISPLAY MATCHES "^(ssd1306|st7789)$")
    message(FATAL_ERROR "SESAME_DISPLAY must be ssd1306 or st7789, not '${SESAME_DISPLAY}'")
endif()
message(STATUS "Sesame board: ${SESAME_BOARD}, display: ${SESAME_DISPLAY}")

# Flash size, PSRAM mode, partition table and console differ per board, so each
# board keeps its own sdkconfig and switching never inherits stale values.
set(SDKCONFIG_DEFAULTS
    "${CMAKE_CURRENT_LIST_DIR}/sdkconfig.defaults"
    "${CMAKE_CURRENT_LIST_DIR}/sdkconfig.defaults.${SESAME_BOARD}")
set(SDKCONFIG "${CMAKE_CURRENT_LIST_DIR}/sdkconfig.${SESAME_BOARD}")

# Shared with the ESP32-CAM camera firmware (../espidf-cam).
set(EXTRA_COMPONENT_DIRS ../components)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)

string(TOUPPER "${SESAME_BOARD}" sesame_board_upper)
string(TOUPPER "${SESAME_DISPLAY}" sesame_display_upper)
idf_build_set_property(COMPILE_DEFINITIONS "SESAME_BOARD_${sesame_board_upper}=1" APPEND)
idf_build_set_property(COMPILE_DEFINITIONS "SESAME_BOARD_NAME=\"${SESAME_BOARD}\"" APPEND)
idf_build_set_property(COMPILE_DEFINITIONS "SESAME_DISPLAY_${sesame_display_upper}=1" APPEND)

project(sesame_robot)
