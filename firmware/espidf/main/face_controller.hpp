#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <mutex>

#include "clock_face.hpp"
#include "color_face.hpp"
#include "oled_display.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_random.h"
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

// Classic: the 128x64 monochrome bitmaps. Color: procedural colour faces
// (color_face.hpp), TFT only; faces without a colour version, such as the
// rock-paper-scissors hands, still show their bitmap.
enum class FaceStyle : uint8_t { Classic, Color };

const char* FaceStyleName(FaceStyle style);
bool ParseFaceStyle(const char* name, FaceStyle* style);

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
    // Hands the screen to an external drawer (such as CameraScreen) and labels
    // the current screen state with `name` until the next request.
    esp_err_t HoldScreen(const char* name);
    // Colour faces need the ST7789 TFT.
    static constexpr bool SupportsColor() { return OledDisplay::kSupportsColor; }
    FaceStyle style() const { return style_.load(); }
    // Switches the face set, saves it in NVS and redraws the current face.
    // Notices, the canvas and the passkey are not affected.
    esp_err_t SetStyle(FaceStyle style);
    bool clock_mode() const { return clock_mode_.load(); }
    // Enables or disables persistent desk-clock mode (saved in NVS).
    esp_err_t SetClockMode(bool on);
    bool HasFace(const char* name) const;
    const char* CurrentFaceName() const;
    bool IsIdle() const;
    // Incremented on external screen changes (not idle director moods), so
    // the idle director can detect user interaction and wake from drowsy/nap.
    uint32_t external_seq() const { return external_seq_.load(); }
    esp_err_t SetIdleMood(const char* name);
    bool ready() const { return display_.ready() && queue_ != nullptr; }

private:
    enum class RequestType : uint8_t { SetFace, Idle, Clock, Passkey, Notice, Canvas, Restyle, Hold };
    struct Request {
        RequestType type = RequestType::SetFace;
        FaceAnimationMode mode = FaceAnimationMode::Loop;
        uint32_t duration_ms = 0;
        char name[32] = {};
    };

    static void TaskEntry(void* context);
    void TaskLoop();
    esp_err_t RequestCanvas(uint32_t duration_ms);
    // Colour look for a firmware face entry name in the current style, or
    // nullptr to draw the bitmap.
    const colorface::Look* ColorLook(const char* name) const;
    // Advances the animation and redraws what changed (everything if `full`).
    void DrawColorFrame(bool full);
    void DrawClockFrame();
    static void FillColor(void* context, int x0, int y0, int x1, int y1, uint16_t* pixels);
    static void FillClock(void* context, int x0, int y0, int x1, int y1, uint16_t* pixels);

    OledDisplay& display_;
    QueueHandle_t queue_ = nullptr;
    TaskHandle_t task_ = nullptr;
    std::atomic<const char*> current_name_{"off"};
    // Persistent storage for HoldScreen()'s name (face task only).
    char hold_name_[32] = {};
    // The last request queued was a canvas, and no timeout has ended it.
    std::atomic<bool> canvas_active_{false};
    // Written by ShowNotice, drawn by the face task.
    std::mutex notice_mutex_;
    std::array<uint8_t, OledDisplay::kBufferSize> notice_{};
    // Written by the canvas calls, drawn by the face task.
    std::mutex canvas_mutex_;
    std::array<uint32_t, OledDisplay::kCanvasCells> canvas_{};
    uint32_t canvas_background_ = 0;

    std::atomic<FaceStyle> style_{FaceStyle::Classic};
    std::atomic<bool> clock_mode_{false};
    std::atomic<uint32_t> external_seq_{0};
    // Owned by the face task.
    colorface::Animator animator_{esp_random};
    ClockFace clock_face_;
    colorface::Rect last_bounds_;
    int64_t last_frame_us_ = 0;
    // Frame statistics, logged every 10 s.
    int64_t stats_start_us_ = 0;
    int64_t stats_busy_us_ = 0;
    uint32_t stats_frames_ = 0;
};

}  // namespace sesame
