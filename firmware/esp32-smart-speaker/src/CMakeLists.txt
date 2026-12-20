idf_component_register(SRCS "bt_speakerphone_main.cpp"
                       INCLUDE_DIRS "." "../include"
                       REQUIRES bt nvs_flash esp_driver_i2s)
