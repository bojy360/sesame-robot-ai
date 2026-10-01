idf_component_register(SRCS "main.cpp" "camera.cpp" "camera_wifi.cpp" "master_link.cpp"
                            "http_server.cpp"
                       INCLUDE_DIRS "."
                       REQUIRES esp_driver_gpio esp_wifi esp_netif esp_event esp_http_server
                                nvs_flash esp_timer esp_hw_support sesame_camlink)
