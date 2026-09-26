#include "oled_display.hpp"

#include <algorithm>
#include <cstring>

extern "C" {
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_oled";
constexpr spi_host_device_t kSpiHost = SPI2_HOST;

}  // namespace

esp_err_t OledDisplay::Initialize() {
    const spi_bus_config_t bus_config = {
        .mosi_io_num = pins_.mosi,
        .miso_io_num = -1,
        .sclk_io_num = pins_.sclk,
        .quadwp_io_num = -1,
        .quadhd_io_num = -1,
        .data4_io_num = -1,
        .data5_io_num = -1,
        .data6_io_num = -1,
        .data7_io_num = -1,
        .data_io_default_level = false,
        .max_transfer_sz = static_cast<int>(kBufferSize),
        .dma_burst_size = 0,
        .flags = SPICOMMON_BUSFLAG_MASTER,
        .isr_cpu_id = ESP_INTR_CPU_AFFINITY_AUTO,
        .intr_flags = 0,
    };
    ESP_RETURN_ON_ERROR(spi_bus_initialize(kSpiHost, &bus_config, SPI_DMA_CH_AUTO),
                        kLogTag, "initialize SPI bus");

    const spi_device_interface_config_t device_config = {
        .command_bits = 0,
        .address_bits = 0,
        .dummy_bits = 0,
        .mode = 0,
        .clock_source = SPI_CLK_SRC_DEFAULT,
        .duty_cycle_pos = 128,
        .cs_ena_pretrans = 0,
        .cs_ena_posttrans = 0,
        .clock_speed_hz = 8 * 1000 * 1000,
        .input_delay_ns = 0,
        .sample_point = SPI_SAMPLING_POINT_PHASE_0,
        .spics_io_num = pins_.cs,
        .flags = 0,
        .queue_size = 1,
        .pre_cb = nullptr,
        .post_cb = nullptr,
    };
    esp_err_t error = spi_bus_add_device(kSpiHost, &device_config, &device_);
    if (error != ESP_OK) {
        spi_bus_free(kSpiHost);
        return error;
    }

    const gpio_config_t output_config = {
        .pin_bit_mask = (1ULL << pins_.dc) | (1ULL << pins_.reset),
        .mode = GPIO_MODE_OUTPUT,
        .pull_up_en = GPIO_PULLUP_DISABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_DISABLE,
    };
    error = gpio_config(&output_config);
    if (error != ESP_OK) return error;

    gpio_set_level(static_cast<gpio_num_t>(pins_.reset), 0);
    vTaskDelay(pdMS_TO_TICKS(20));
    gpio_set_level(static_cast<gpio_num_t>(pins_.reset), 1);
    vTaskDelay(pdMS_TO_TICKS(20));

    // SSD1306, 128x64, internal charge pump, horizontal addressing.
    static constexpr uint8_t kInitCommands[] = {
        0xAE,       // display off
        0xD5, 0x80,
        0xA8, 0x3F,
        0xD3, 0x00,
        0x40,
        0x8D, 0x14,
        0x20, 0x00,
        0xA1,
        0xC8,
        0xDA, 0x12,
        0x81, 0xCF,
        0xD9, 0xF1,
        0xDB, 0x40,
        0xA4,
        0xA6,
        0x2E,
        0xAF,
    };
    ESP_RETURN_ON_ERROR(SendCommands(kInitCommands, sizeof(kInitCommands)),
                        kLogTag, "initialize SSD1306");
    ready_ = true;
    ESP_RETURN_ON_ERROR(Clear(), kLogTag, "clear SSD1306");
    ESP_LOGI(kLogTag, "SSD1306 SPI ready: D0=%d D1=%d CS=%d DC=%d RES=%d",
             pins_.sclk, pins_.mosi, pins_.cs, pins_.dc, pins_.reset);
    return ESP_OK;
}

esp_err_t OledDisplay::SendCommand(uint8_t command) {
    return SendCommands(&command, 1);
}

esp_err_t OledDisplay::SendCommands(const uint8_t* commands, size_t length) {
    if (device_ == nullptr || commands == nullptr || length == 0) return ESP_ERR_INVALID_ARG;
    gpio_set_level(static_cast<gpio_num_t>(pins_.dc), 0);
    spi_transaction_t transaction = {};
    transaction.length = length * 8;
    transaction.tx_buffer = commands;
    return spi_device_transmit(device_, &transaction);
}

esp_err_t OledDisplay::SendData(const uint8_t* data, size_t length) {
    if (device_ == nullptr || data == nullptr || length == 0) return ESP_ERR_INVALID_ARG;
    gpio_set_level(static_cast<gpio_num_t>(pins_.dc), 1);
    spi_transaction_t transaction = {};
    transaction.length = length * 8;
    transaction.tx_buffer = data;
    return spi_device_transmit(device_, &transaction);
}

esp_err_t OledDisplay::Flush() {
    static constexpr uint8_t kWindow[] = {0x21, 0, 127, 0x22, 0, 7};
    ESP_RETURN_ON_ERROR(SendCommands(kWindow, sizeof(kWindow)), kLogTag,
                        "set SSD1306 window");
    return SendData(framebuffer_.data(), framebuffer_.size());
}

esp_err_t OledDisplay::Clear() {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    framebuffer_.fill(0);
    return Flush();
}

esp_err_t OledDisplay::DrawDigits(const char* digits) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (digits == nullptr) return ESP_ERR_INVALID_ARG;
    // 5x7 digit glyphs, one byte per row, bit 4 = leftmost column.
    static constexpr uint8_t kFont[10][7] = {
        {0x0e, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0e}, {0x04, 0x0c, 0x04, 0x04, 0x04, 0x04, 0x0e},
        {0x0e, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1f}, {0x1f, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0e},
        {0x02, 0x06, 0x0a, 0x12, 0x1f, 0x02, 0x02}, {0x1f, 0x10, 0x1e, 0x01, 0x01, 0x11, 0x0e},
        {0x06, 0x08, 0x10, 0x1e, 0x11, 0x11, 0x0e}, {0x1f, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08},
        {0x0e, 0x11, 0x11, 0x0e, 0x11, 0x11, 0x0e}, {0x0e, 0x11, 0x11, 0x0f, 0x01, 0x02, 0x0c},
    };
    constexpr int kScale = 3;
    constexpr int kAdvance = 6 * kScale;  // 5 columns + 1 gap
    const int count = static_cast<int>(strlen(digits));
    const int width = count * kAdvance - kScale;
    if (width > kWidth) return ESP_ERR_INVALID_ARG;
    const int left = (kWidth - width) / 2;
    const int top = (kHeight - 7 * kScale) / 2;
    framebuffer_.fill(0);
    for (int i = 0; i < count; ++i) {
        if (digits[i] < '0' || digits[i] > '9') return ESP_ERR_INVALID_ARG;
        const uint8_t* glyph = kFont[digits[i] - '0'];
        for (int row = 0; row < 7; ++row) {
            for (int column = 0; column < 5; ++column) {
                if ((glyph[row] & (0x10U >> column)) == 0) continue;
                for (int dy = 0; dy < kScale; ++dy) {
                    for (int dx = 0; dx < kScale; ++dx) {
                        const int x = left + i * kAdvance + column * kScale + dx;
                        const int y = top + row * kScale + dy;
                        framebuffer_[(y / 8) * kWidth + x] |= static_cast<uint8_t>(1U << (y & 7));
                    }
                }
            }
        }
    }
    return Flush();
}

esp_err_t OledDisplay::DrawImage2CppBitmap(const uint8_t* bitmap) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (bitmap == nullptr) return ESP_ERR_INVALID_ARG;
    framebuffer_.fill(0);
    // Existing face assets are image2cpp/Adafruit-GFX row-major, MSB first.
    // SSD1306 RAM is page-major with eight vertical pixels in each byte.
    for (int y = 0; y < kHeight; ++y) {
        for (int x = 0; x < kWidth; ++x) {
            const uint8_t source = bitmap[y * (kWidth / 8) + x / 8];
            if ((source & (0x80U >> (x & 7))) != 0) {
                framebuffer_[(y / 8) * kWidth + x] |= static_cast<uint8_t>(1U << (y & 7));
            }
        }
    }
    return Flush();
}

}  // namespace sesame
