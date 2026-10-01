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
    esp_err_t Initialize();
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
    bool flash_on_ = false;
};

}  // namespace sesame
