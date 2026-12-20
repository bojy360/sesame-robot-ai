#pragma once

#include <atomic>

#include "camera_controller.hpp"
#include "camera_link.hpp"
#include "face_controller.hpp"
#include "oled_display.hpp"

extern "C" {
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
}

namespace sesame {

// Streams live camera frames onto the robot's 240x240 ST7789 TFT display.
// Controlled over BLE via `cam.screen`. When the camera is attached locally
// (OV2640 DVP), frames come from CameraController; when linked to a remote
// ESP32-CAM module, frames are fetched from `http://<camIp>/capture` so the
// phone's `:81/stream` remains unaffected.
class CameraScreen {
public:
    CameraScreen(OledDisplay& display, FaceController& faces, CameraController& camera,
                 CameraLink* camera_link = nullptr)
        : display_(display), faces_(faces), camera_(camera), camera_link_(camera_link) {}

    static constexpr bool supported() { return OledDisplay::kSupportsColor; }
    bool enabled() const { return enabled_.load(); }
    esp_err_t SetEnabled(bool on);

private:
    static void TaskEntry(void* context);
    static void FetchTaskEntry(void* context);
    void TaskLoop();
    void FetchLoop();
    bool RenderLocalFrame();
    bool FetchRemoteFrame(uint8_t* dst, size_t max_len, size_t* out_len, int64_t* fetch_us);
    bool DecodeAndDraw(const uint8_t* jpeg, size_t len, int64_t* decode_us, int64_t* draw_us);
    bool EnsureFrameBuffer();

    OledDisplay& display_;
    FaceController& faces_;
    CameraController& camera_;
    CameraLink* camera_link_;

    std::atomic<bool> enabled_{false};
    TaskHandle_t task_ = nullptr;
    TaskHandle_t fetch_task_ = nullptr;
    SemaphoreHandle_t frame_ready_ = nullptr;
    uint16_t* frame_buf_ = nullptr;   // 240x240 big-endian RGB565
    uint16_t* decode_buf_ = nullptr;  // Intermediate decoded RGB565 buffer
    uint8_t* http_buf_[2] = {};       // Ping-pong remote JPEG buffers
    std::atomic<int> ready_slot_{-1};
    size_t slot_len_[2] = {};
    int64_t slot_fetch_us_[2] = {};
    int write_slot_ = 0;
    void* http_client_ = nullptr;     // Persistent esp_http_client handle
    char http_ip_[16] = {};
};

}  // namespace sesame
