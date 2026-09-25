idf_component_register(SRCS "main.cpp" "servo_controller.cpp" "motion_controller.cpp"
                            "web_controller.cpp"
                       INCLUDE_DIRS "."
                       REQUIRES esp_driver_i2c esp_wifi esp_netif esp_event
                                esp_http_server nvs_flash)
