idf_component_register(SRCS "clock_face.cpp" "ota_updater.cpp" "art_store.cpp" "color_face.cpp" "gimbal_controller.cpp" "main.cpp" "servo_controller.cpp" "motion_controller.cpp" "ble_controller.cpp"
                            "oled_display.cpp" "face_controller.cpp" "web_controller.cpp" "json_fields.cpp" "wifi_manager.cpp" "camera_controller.cpp" "camera_link.cpp" "camera_screen.cpp"
                            "battery_estimator.cpp" "power_monitor.cpp"
                       INCLUDE_DIRS "."
                       REQUIRES esp_driver_i2c esp_driver_spi esp_driver_gpio esp_driver_usb_serial_jtag
                                esp_wifi esp_netif esp_event spiffs
                                esp_http_server esp_http_client nvs_flash bt esp_app_format app_update esp_timer
                                espressif__esp_jpeg sesame_camlink
                       PRIV_REQUIRES esp_driver_mcpwm)
