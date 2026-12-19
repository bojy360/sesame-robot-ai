#pragma once

#include <cstddef>
#include <cstdint>

#include "sdkconfig.h"

extern "C" {
#include "esp_camera.h"
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
}

// The SuperMini exposes too few edge pins for the 15-wire DVP bus, and its
// display uses GPIO 7 and 10 (camera HREF and D0).
#if defined(SESAME_BOARD_SUPERMINI) && defined(CONFIG_SESAME_CAMERA_LOCAL)
#error "SuperMini: select Camera -> ESP32-CAM camera module in idf.py menuconfig"
#endif

namespace sesame {

// Parallel (DVP) wiring for the OV2640 breakout labelled "BYDZ OV2640".
// The breakout has its own oscillator and no XCLK pin, so the ESP32-S3 does
// not generate a camera clock. GPIO 8/9 (PCA9685), 11-15 (OLED), 26-32
// (flash) and 35-37 (octal PSRAM) are already taken.
struct CameraPins {
    int sda = 4;
    int scl = 5;
    int vsync = 6;    // Breakout "VS"
    int href = 7;
    int pclk = 16;
    int d0 = 10;
    int d1 = 17;
    int d2 = 18;
    int d3 = 21;
    int d4 = 39;
    int d5 = 40;
    int d6 = 41;
    int d7 = 42;
    // Optional pins, set in menuconfig (-1 = not wired).
    int reset = CONFIG_SESAME_CAMERA_RESET_GPIO;  // Active low; -1 if tied to 3.3V
    int pwdn = CONFIG_SESAME_CAMERA_PWDN_GPIO;    // Active high; -1 if tied to GND
    int flash = CONFIG_SESAME_CAMERA_FLASH_GPIO;  // Fill-light LEDs, active high
    int xclk = -1;    // Supplied by the breakout's oscillator
};

class CameraController {
public:
    explicit CameraController(CameraPins pins = {}) : pins_(pins) {}

    esp_err_t Initialize();
    bool ready() const { return ready_; }

    // Hands one fresh JPEG frame to `sink`; the frame is only valid during the
    // call and is returned to the driver afterwards.
    using FrameSink = esp_err_t (*)(const camera_fb_t& frame, void* context);
    esp_err_t CaptureJpeg(FrameSink sink, void* context);

    esp_err_t SetFlash(bool on);
    bool flash_on() const { return flash_on_; }

private:
    CameraPins pins_;
    SemaphoreHandle_t mutex_ = nullptr;
    bool ready_ = false;
    bool flash_on_ = false;
};

}  // namespace sesame
