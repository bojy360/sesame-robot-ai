#pragma once

#include <atomic>
#include <cstdint>

#include "oled_display.hpp"

extern "C" {
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
}

namespace sesame {

enum class FaceAnimationMode : uint8_t {
    Loop,
    Once,
    Boomerang,
};

class FaceController {
public:
    explicit FaceController(OledDisplay& display) : display_(display) {}

    esp_err_t Start();
    esp_err_t SetFace(const char* name,
                      FaceAnimationMode mode = FaceAnimationMode::Loop);
    esp_err_t EnterIdle();
    // Shows a six-digit BLE pairing passkey until the next face request.
    esp_err_t ShowPasskey(uint32_t passkey);
    bool HasFace(const char* name) const;
    const char* CurrentFaceName() const;
    bool ready() const { return display_.ready() && queue_ != nullptr; }

private:
    enum class RequestType : uint8_t { SetFace, Idle, Passkey };
    struct Request {
        RequestType type = RequestType::SetFace;
        FaceAnimationMode mode = FaceAnimationMode::Loop;
        char name[32] = {};
    };

    static void TaskEntry(void* context);
    void TaskLoop();

    OledDisplay& display_;
    QueueHandle_t queue_ = nullptr;
    TaskHandle_t task_ = nullptr;
    std::atomic<const char*> current_name_{"off"};
};

}  // namespace sesame
