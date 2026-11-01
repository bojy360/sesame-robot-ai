#pragma once

#include "sdkconfig.h"

extern "C" {
#include "esp_camera.h"
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
}

namespace sesame {

// OV2640 on the AI-Thinker ESP32-CAM board. The pins are fixed by the board.
class Camera {
public:
    // Clean on Wi-Fi channels 1, 2, 6, 7, 11, 12 and 13 (see CleanClockHz).
    static constexpr int kDefaultClockHz = 80000000 / 3;

    // The sensor clock (XCLK) for Wi-Fi `channel`: of the clocks the LEDC
    // makes exactly from the 80 MHz bus (80/3, 80/4, 80/5 MHz), the one
    // whose harmonics stay farthest from the channel's centre.
    static int CleanClockHz(uint8_t channel);

    esp_err_t Initialize(int xclk_hz = kDefaultClockHz);
    // Restarts the sensor at `xclk_hz` unless it already runs at it.
    esp_err_t SetClock(int xclk_hz);
    int clock_hz() const { return xclk_hz_; }
    // Releases the sensor, its DMA and frame buffers (for a firmware update);
    // a capture waiting meanwhile fails. Initialize() starts it again.
    void Stop();
    bool ready() const { return ready_; }

    // Hands one fresh JPEG frame to `sink`; the frame is only valid during the
    // call and is returned to the driver afterwards.
    using FrameSink = esp_err_t (*)(const camera_fb_t& frame, void* context);
    esp_err_t CaptureJpeg(FrameSink sink, void* context);

    // White flash LED on GPIO 4. Very bright and power hungry: photos only.
    esp_err_t SetFlash(bool on);
    bool flash_on() const { return flash_on_; }

private:
    SemaphoreHandle_t mutex_ = nullptr;
    bool ready_ = false;
    int xclk_hz_ = kDefaultClockHz;
    bool flash_on_ = false;
};

}  // namespace sesame
