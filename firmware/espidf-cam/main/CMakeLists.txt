idf_component_register(SRCS "main.cpp" "camera.cpp" "camera_wifi.cpp" "master_link.cpp"
                            "http_server.cpp" "ota_updater.cpp" "crash_report.cpp"
                       INCLUDE_DIRS "."
                       EMBED_TXTFILES "debug.html"
                       REQUIRES esp_driver_gpio esp_wifi esp_netif esp_event esp_http_server
                                nvs_flash esp_timer esp_hw_support app_update esp_app_format espcoredump
                                sesame_camlink)
