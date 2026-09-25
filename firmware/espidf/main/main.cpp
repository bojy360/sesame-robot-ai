#include <algorithm>
#include <cstdint>

extern "C" {
#include "driver/i2c_master.h"
#include "esp_check.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace {

constexpr char kLogTag[] = "sesame";
constexpr gpio_num_t kI2cSda = GPIO_NUM_8;
constexpr gpio_num_t kI2cScl = GPIO_NUM_9;
constexpr uint8_t kPca9685Address = 0x40;
constexpr uint32_t kI2cFrequencyHz = 400000;
constexpr uint16_t kServoMinUs = 732;
constexpr uint16_t kServoMaxUs = 2929;
constexpr uint8_t kPcaMode1 = 0x00;
constexpr uint8_t kPcaPrescale = 0xfe;
constexpr uint8_t kPcaLed0OnLow = 0x06;

i2c_master_bus_handle_t i2c_bus = nullptr;
i2c_master_dev_handle_t pca9685 = nullptr;

esp_err_t WritePca(uint8_t reg, const uint8_t* data, size_t length) {
    uint8_t buffer[6] = {reg};
    if (length > sizeof(buffer) - 1) {
        return ESP_ERR_INVALID_SIZE;
    }
    for (size_t i = 0; i < length; ++i) {
        buffer[i + 1] = data[i];
    }
    return i2c_master_transmit(pca9685, buffer, length + 1, 100);
}

esp_err_t InitializePca9685() {
    i2c_master_bus_config_t bus_config = {};
    bus_config.i2c_port = I2C_NUM_0;
    bus_config.sda_io_num = kI2cSda;
    bus_config.scl_io_num = kI2cScl;
    bus_config.clk_source = I2C_CLK_SRC_DEFAULT;
    bus_config.glitch_ignore_cnt = 7;
    bus_config.flags.enable_internal_pullup = true;
    ESP_RETURN_ON_ERROR(i2c_new_master_bus(&bus_config, &i2c_bus), kLogTag,
                        "create I2C bus");

    i2c_device_config_t device_config = {};
    device_config.dev_addr_length = I2C_ADDR_BIT_LEN_7;
    device_config.device_address = kPca9685Address;
    device_config.scl_speed_hz = kI2cFrequencyHz;
    ESP_RETURN_ON_ERROR(i2c_master_bus_add_device(i2c_bus, &device_config, &pca9685),
                        kLogTag, "add PCA9685");

    // Program 50 Hz PWM: prescale = round(25 MHz / (4096 * 50 Hz)) - 1 = 121.
    const uint8_t sleep = 0x10;
    const uint8_t prescale = 121;
    const uint8_t wake = 0x00;
    // RESTART plus AI (auto-increment) allows each four-byte LED register
    // update below to reach ON_L, ON_H, OFF_L, and OFF_H in one I2C transfer.
    const uint8_t restart_auto_increment = 0xa1;
    ESP_RETURN_ON_ERROR(WritePca(kPcaMode1, &sleep, 1), kLogTag, "sleep PCA9685");
    ESP_RETURN_ON_ERROR(WritePca(kPcaPrescale, &prescale, 1), kLogTag, "set PCA9685 frequency");
    ESP_RETURN_ON_ERROR(WritePca(kPcaMode1, &wake, 1), kLogTag, "wake PCA9685");
    vTaskDelay(pdMS_TO_TICKS(5));
    ESP_RETURN_ON_ERROR(WritePca(kPcaMode1, &restart_auto_increment, 1), kLogTag,
                        "restart PCA9685");
    return ESP_OK;
}

esp_err_t SetServoAngle(uint8_t channel, int angle) {
    if (channel >= 8) {
        return ESP_ERR_INVALID_ARG;
    }
    angle = std::clamp(angle, 0, 180);
    const uint32_t pulse_us = kServoMinUs +
        (static_cast<uint32_t>(kServoMaxUs - kServoMinUs) * angle) / 180;
    const uint16_t ticks = (pulse_us * 4096) / 20000;
    const uint8_t values[] = {
        0x00, 0x00, static_cast<uint8_t>(ticks & 0xff),
        static_cast<uint8_t>((ticks >> 8) & 0x0f),
    };
    return WritePca(kPcaLed0OnLow + channel * 4, values, sizeof(values));
}

}  // namespace

extern "C" void app_main(void) {
    ESP_ERROR_CHECK(InitializePca9685());
    ESP_ERROR_CHECK(SetServoAngle(0, 90));
    ESP_LOGI(kLogTag, "PCA9685 ready. CH0 is at 90 degrees; test without a horn or load.");

    // Network, web control, OLED, animations, and XiaoZhi MCP tools are added
    // as ESP-IDF components around this hardware-control layer.
    while (true) {
        vTaskDelay(pdMS_TO_TICKS(1000));
    }
}
