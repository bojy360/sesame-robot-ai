#pragma once

#include <array>
#include <cstdint>

extern "C" {
#include "driver/spi_master.h"
#include "esp_err.h"
}

namespace sesame {

// Four-wire SPI wiring for the 0.96-inch 128x64 SSD1306 module.
// PCA9685 remains on the separate I2C bus at GPIO 8/9.
struct OledPins {
    int sclk = 11;   // OLED D0
    int mosi = 12;   // OLED D1
    int cs = 13;
    int dc = 14;
    int reset = 15;
};

class OledDisplay {
public:
    static constexpr int kWidth = 128;
    static constexpr int kHeight = 64;
    static constexpr size_t kBufferSize = kWidth * kHeight / 8;

    explicit OledDisplay(OledPins pins = {}) : pins_(pins) {}

    esp_err_t Initialize();
    esp_err_t DrawImage2CppBitmap(const uint8_t* bitmap);
    esp_err_t Clear();
    // Draws a row of large digits (0-9 only) centred on the screen, e.g. a
    // BLE pairing passkey.
    esp_err_t DrawDigits(const char* digits);
    bool ready() const { return ready_; }
    const OledPins& pins() const { return pins_; }

private:
    esp_err_t SendCommand(uint8_t command);
    esp_err_t SendCommands(const uint8_t* commands, size_t length);
    esp_err_t SendData(const uint8_t* data, size_t length);
    esp_err_t Flush();

    OledPins pins_;
    spi_device_handle_t device_ = nullptr;
    std::array<uint8_t, kBufferSize> framebuffer_{};
    bool ready_ = false;
};

}  // namespace sesame
