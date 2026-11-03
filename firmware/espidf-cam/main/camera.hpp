#pragma once

#include "sdkconfig.h"

extern "C" {
#include "esp_camera.h"
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
}

namespace sesame {

// Camera on the AI-Thinker ESP32-CAM or emakefun ESP32S3-CAM board, chosen by
// the build target. The pins are fixed by the board. An OV2640 makes JPEG
// itself; a GC2145 is found at start-up and encoded in software.
class Camera {
public:
    Camera();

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

    // Debug page (/control), until reboot: restarts the sensor with this
    // frame size and JPEG quality (4-63, lower is better and larger).
    esp_err_t Configure(framesize_t frame_size, int quality);
    framesize_t frame_size() const { return frame_size_; }
    int quality() const { return quality_; }
    // A fixed XCLK instead of the channel's clean one; 0 = automatic.
    void set_clock_override(int xclk_hz) { clock_override_hz_ = xclk_hz; }
    int clock_override() const { return clock_override_hz_; }
    // Releases the sensor, its DMA and frame buffers (for a firmware update);
    // a capture waiting meanwhile fails. Initialize() starts it again.
    void Stop();
    bool ready() const { return ready_; }

    // Hands one fresh JPEG frame to `sink`; the frame is only valid during the
    // call and is returned to the driver afterwards.
    using FrameSink = esp_err_t (*)(const camera_fb_t& frame, void* context);
    esp_err_t CaptureJpeg(FrameSink sink, void* context);

    // White flash LED (GPIO 4 on the ESP32-CAM, where it is very bright and
    // power hungry; GPIO 3 on the ESP32S3-CAM). Photos only.
    esp_err_t SetFlash(bool on);
    bool flash_on() const { return flash_on_; }

private:
    SemaphoreHandle_t mutex_ = nullptr;
    bool ready_ = false;
    int xclk_hz_ = kDefaultClockHz;
    framesize_t frame_size_;
    int quality_ = CONFIG_SESAME_CAM_JPEG_QUALITY;
    int clock_override_hz_ = 0;
    bool flash_on_ = false;
    // Set once the sensor turned out to have no JPEG output.
    bool software_jpeg_ = false;
};

}  // namespace sesame
