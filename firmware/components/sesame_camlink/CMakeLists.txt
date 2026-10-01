idf_component_register(SRCS "camlink_protocol.cpp"
                       INCLUDE_DIRS "include"
                       REQUIRES esp_wifi mbedtls esp_hw_support)
