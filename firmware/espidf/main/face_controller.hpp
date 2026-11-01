#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <mutex>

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
    // Shows a full-screen image2cpp bitmap (OledDisplay::kBufferSize bytes,
    // row-major, MSB first) for `duration_ms`, then returns to idle. Any
    // face request made meanwhile replaces it.
    esp_err_t ShowNotice(const uint8_t* bitmap, uint32_t duration_ms);
    // The App's live pixel drawing (OledDisplay::kCanvasSize squared cells,
    // RGB888). ClearCanvas fills it with `background`, PaintCanvas sets
    // `count` cells (indexes y * 16 + x) to `rgb`; both show the canvas until
    // ShowCanvas or a face request. ShowCanvas keeps it for `duration_ms`,
    // then returns to idle. A face request meanwhile replaces it; the next
    // paint shows the whole canvas again.
    esp_err_t ClearCanvas(uint32_t background);
    esp_err_t PaintCanvas(uint32_t rgb, const uint8_t* cells, size_t count);
    esp_err_t ShowCanvas(uint32_t duration_ms);
    // Returns to idle if the canvas is (or is about to be) on screen; leaves
    // any other face alone.
    esp_err_t CloseCanvas();
    bool HasFace(const char* name) const;
    const char* CurrentFaceName() const;
    bool ready() const { return display_.ready() && queue_ != nullptr; }

private:
    enum class RequestType : uint8_t { SetFace, Idle, Passkey, Notice, Canvas };
    struct Request {
        RequestType type = RequestType::SetFace;
        FaceAnimationMode mode = FaceAnimationMode::Loop;
        uint32_t duration_ms = 0;
        char name[32] = {};
    };

    static void TaskEntry(void* context);
    void TaskLoop();
    esp_err_t RequestCanvas(uint32_t duration_ms);

    OledDisplay& display_;
    QueueHandle_t queue_ = nullptr;
    TaskHandle_t task_ = nullptr;
    std::atomic<const char*> current_name_{"off"};
    // The last request queued was a canvas, and no timeout has ended it.
    std::atomic<bool> canvas_active_{false};
    // Written by ShowNotice, drawn by the face task.
    std::mutex notice_mutex_;
    std::array<uint8_t, OledDisplay::kBufferSize> notice_{};
    // Written by the canvas calls, drawn by the face task.
    std::mutex canvas_mutex_;
    std::array<uint32_t, OledDisplay::kCanvasCells> canvas_{};
    uint32_t canvas_background_ = 0;
};

}  // namespace sesame
