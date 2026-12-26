#include "face_controller.hpp"

#include <algorithm>
#include <cstdio>
#include <cstring>

#include "../../face-bitmaps.h"

extern "C" {
#include "esp_log.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "nvs.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_face";
constexpr uint8_t kMaxFrames = 6;
constexpr char kNvsNamespace[] = "sesame_face";
constexpr char kNvsStyleKey[] = "style";
constexpr char kNvsClockKey[] = "clock";
// Colour faces: at most 25 fps, and at least 8 ms of rest per frame so the
// lower-priority tasks keep running.
constexpr int64_t kColorFramePeriodUs = 40000;
constexpr uint32_t kColorMinRestMs = 8;
constexpr int64_t kStatsPeriodUs = 10 * 1000 * 1000;

struct FaceEntry {
    const char* name;
    const uint8_t* frames[kMaxFrames];
    uint8_t fps;
};

#define FACE_ENTRY(name, rate) \
    {#name, {epd_bitmap_##name, epd_bitmap_##name##_1, epd_bitmap_##name##_2, \
             epd_bitmap_##name##_3, epd_bitmap_##name##_4, epd_bitmap_##name##_5}, rate}

// Keep the legacy per-face rates. Undefined weak frames resolve to nullptr.
const FaceEntry kFaces[] = {
    FACE_ENTRY(walk, 1), FACE_ENTRY(rest, 1), FACE_ENTRY(swim, 1),
    FACE_ENTRY(dance, 1), FACE_ENTRY(wave, 1), FACE_ENTRY(point, 5),
    FACE_ENTRY(stand, 1), FACE_ENTRY(cute, 1), FACE_ENTRY(pushup, 1),
    FACE_ENTRY(freaky, 1), FACE_ENTRY(bow, 1), FACE_ENTRY(worm, 1),
    FACE_ENTRY(shake, 1), FACE_ENTRY(shrug, 1), FACE_ENTRY(dead, 2),
    FACE_ENTRY(crab, 1), FACE_ENTRY(defualt, 1), FACE_ENTRY(idle, 1),
    FACE_ENTRY(idle_blink, 7), FACE_ENTRY(happy, 1), FACE_ENTRY(talk_happy, 1),
    FACE_ENTRY(sad, 1), FACE_ENTRY(talk_sad, 1), FACE_ENTRY(angry, 1),
    FACE_ENTRY(talk_angry, 1), FACE_ENTRY(surprised, 1),
    FACE_ENTRY(talk_surprised, 1), FACE_ENTRY(sleepy, 1),
    FACE_ENTRY(talk_sleepy, 1), FACE_ENTRY(love, 1), FACE_ENTRY(talk_love, 1),
    FACE_ENTRY(excited, 1), FACE_ENTRY(talk_excited, 1),
    FACE_ENTRY(confused, 1), FACE_ENTRY(talk_confused, 1),
    FACE_ENTRY(thinking, 1), FACE_ENTRY(talk_thinking, 1),
    // Shown by the App while its shallow brain is thinking.
    FACE_ENTRY(brainstorm, 3),
    // Rock-paper-scissors hands shown by the App's game.
    FACE_ENTRY(rps_rock, 1), FACE_ENTRY(rps_scissors, 1), FACE_ENTRY(rps_paper, 1),
};

#undef FACE_ENTRY

const FaceEntry* FindFace(const char* name) {
    if (name == nullptr) return nullptr;
    // The legacy asset bundle has no stand/default bitmap. Keep those public
    // names useful by resolving them to the closest available faces.
    const char* lookup = name;
    if (strcasecmp(name, "default") == 0 || strcasecmp(name, "defualt") == 0) {
        lookup = "rest";
    } else if (strcasecmp(name, "stand") == 0) {
        lookup = "idle";
    }
    for (const FaceEntry& face : kFaces) {
        if (strcasecmp(lookup, face.name) == 0 && face.frames[0] != nullptr) return &face;
    }
    return nullptr;
}

const FaceEntry* FallbackFace() {
    const FaceEntry* face = FindFace("rest");
    return face != nullptr ? face : FindFace("idle");
}

uint8_t FrameCount(const FaceEntry& face) {
    uint8_t count = 0;
    while (count < kMaxFrames && face.frames[count] != nullptr) ++count;
    return count;
}

uint32_t FrameDelayMs(const FaceEntry& face) {
    return 1000U / std::max<uint8_t>(1, face.fps);
}

}  // namespace

const char* FaceStyleName(FaceStyle style) {
    return style == FaceStyle::Color ? "color" : "classic";
}

bool ParseFaceStyle(const char* name, FaceStyle* style) {
    if (name == nullptr || style == nullptr) return false;
    if (strcasecmp(name, "classic") == 0) {
        *style = FaceStyle::Classic;
    } else if (strcasecmp(name, "color") == 0) {
        *style = FaceStyle::Color;
    } else {
        return false;
    }
    return true;
}

esp_err_t FaceController::Start() {
    // Colour faces are the default on the TFT; NVS (initialised by main)
    // keeps the App's choice.
    ClockFace::InitTimeZone();
    FaceStyle style = SupportsColor() ? FaceStyle::Color : FaceStyle::Classic;
    bool clock_mode = false;
    nvs_handle_t nvs;
    if (nvs_open(kNvsNamespace, NVS_READONLY, &nvs) == ESP_OK) {
        uint8_t saved = 0;
        if (nvs_get_u8(nvs, kNvsStyleKey, &saved) == ESP_OK && saved <= 1) {
            style = static_cast<FaceStyle>(saved);
        }
        uint8_t saved_clock = 0;
        if (nvs_get_u8(nvs, kNvsClockKey, &saved_clock) == ESP_OK) {
            clock_mode = saved_clock != 0;
        }
        nvs_close(nvs);
    }
    if (!SupportsColor()) {
        style = FaceStyle::Classic;
        clock_mode = false;
    }
    style_.store(style);
    clock_mode_.store(clock_mode);

    esp_err_t error = display_.Initialize();
    if (error != ESP_OK) {
        ESP_LOGE(kLogTag, "OLED disabled: %s", esp_err_to_name(error));
        return error;
    }
    queue_ = xQueueCreate(1, sizeof(Request));
    if (queue_ == nullptr) return ESP_ERR_NO_MEM;
    // Below the motion, gimbal and network tasks: a colour frame is the
    // first thing to give way. On the second core, clear of Wi-Fi and BLE.
    const BaseType_t core = portNUM_PROCESSORS > 1 ? 1 : 0;
    if (xTaskCreatePinnedToCore(TaskEntry, "sesame_face", 6144, this, 3, &task_, core) !=
        pdPASS) {
        vQueueDelete(queue_);
        queue_ = nullptr;
        return ESP_ERR_NO_MEM;
    }
    ESP_LOGI(kLogTag, "face style %s", FaceStyleName(style));
    return EnterIdle();
}

esp_err_t FaceController::SetStyle(FaceStyle style) {
    if (style == FaceStyle::Color && !SupportsColor()) return ESP_ERR_NOT_SUPPORTED;
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    nvs_handle_t nvs;
    esp_err_t error = nvs_open(kNvsNamespace, NVS_READWRITE, &nvs);
    if (error == ESP_OK) {
        error = nvs_set_u8(nvs, kNvsStyleKey, static_cast<uint8_t>(style));
        if (error == ESP_OK) error = nvs_commit(nvs);
        nvs_close(nvs);
    }
    if (error != ESP_OK) {
        ESP_LOGW(kLogTag, "face style not saved: %s", esp_err_to_name(error));
    }
    if (style_.exchange(style) == style) return ESP_OK;
    // A queued request redraws in the new style anyway; never replace it.
    if (uxQueueMessagesWaiting(queue_) == 0) {
        Request request = {};
        request.type = RequestType::Restyle;
        xQueueSend(queue_, &request, 0);
    }
    return ESP_OK;
}

esp_err_t FaceController::SetClockMode(bool on) {
    if (on && !SupportsColor()) return ESP_ERR_NOT_SUPPORTED;
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    nvs_handle_t nvs;
    if (nvs_open(kNvsNamespace, NVS_READWRITE, &nvs) == ESP_OK) {
        if (nvs_set_u8(nvs, kNvsClockKey, on ? 1 : 0) == ESP_OK) nvs_commit(nvs);
        nvs_close(nvs);
    }
    clock_mode_.store(on);
    if (on) {
        external_seq_.fetch_add(1);
        Request request = {};
        request.type = RequestType::Clock;
        canvas_active_ = false;
        return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
    }
    return ESP_OK;
}

const colorface::Look* FaceController::ColorLook(const char* name) const {
    if (style_.load() != FaceStyle::Color) return nullptr;
    return colorface::FindLook(name);
}

void FaceController::FillColor(void* context, int x0, int y0, int x1, int y1,
                               uint16_t* pixels) {
    static_cast<FaceController*>(context)->animator_.Render(x0, y0, x1, y1, pixels);
}

void FaceController::FillClock(void* context, int x0, int y0, int x1, int y1,
                               uint16_t* pixels) {
    static_cast<FaceController*>(context)->clock_face_.Render(x0, y0, x1, y1, pixels);
}

void FaceController::DrawClockFrame() {
    const int64_t start = esp_timer_get_time();
    const float dt =
        last_frame_us_ == 0 ? 0.0f : std::clamp((start - last_frame_us_) / 1e6f, 0.0f, 0.1f);
    last_frame_us_ = start;
    clock_face_.Step(dt);
    ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawRegion(
        0, 0, OledDisplay::kPanelPixels - 1, OledDisplay::kPanelPixels - 1, FillClock, this));
}

void FaceController::DrawColorFrame(bool full) {
    const int64_t start = esp_timer_get_time();
    const float dt = full ? 0.0f
                          : std::clamp((start - last_frame_us_) / 1e6f, 0.0f, 0.1f);
    last_frame_us_ = start;
    animator_.Step(dt);
    const colorface::Rect bounds = animator_.Bounds();
    const colorface::Rect region =
        full ? colorface::Rect{0, 0, OledDisplay::kPanelPixels - 1,
                               OledDisplay::kPanelPixels - 1}
             : colorface::Union(bounds, last_bounds_);
    last_bounds_ = bounds;
    ESP_ERROR_CHECK_WITHOUT_ABORT(
        display_.DrawRegion(region.x0, region.y0, region.x1, region.y1, FillColor, this));

    const int64_t end = esp_timer_get_time();
    if (stats_frames_ == 0) stats_start_us_ = start;
    stats_busy_us_ += end - start;
    ++stats_frames_;
    if (end - stats_start_us_ >= kStatsPeriodUs) {
        ESP_LOGI(kLogTag, "color face: %.1f fps, %.1f ms/frame",
                 stats_frames_ * 1e6 / (end - stats_start_us_),
                 stats_busy_us_ / 1000.0 / stats_frames_);
        stats_frames_ = 0;
        stats_busy_us_ = 0;
    }
}

bool FaceController::HasFace(const char* name) const {
    if (name != nullptr && strcasecmp(name, "clock") == 0) return SupportsColor();
    return FindFace(name) != nullptr || ColorLook(name) != nullptr;
}

bool FaceController::IsIdle() const {
    return !canvas_active_.load() && strcmp(current_name_.load(), "idle") == 0;
}

esp_err_t FaceController::SetFace(const char* name, FaceAnimationMode mode) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    if (name != nullptr && strcasecmp(name, "clock") == 0) {
        return SetClockMode(true);
    }
    const FaceEntry* face = FindFace(name);
    const colorface::Look* color_look = face == nullptr ? ColorLook(name) : nullptr;
    if (face == nullptr && color_look == nullptr) return ESP_ERR_NOT_FOUND;
    external_seq_.fetch_add(1);
    Request request = {};
    request.type = RequestType::SetFace;
    request.mode = mode;
    strlcpy(request.name, face != nullptr ? face->name : colorface::LookName(color_look),
            sizeof(request.name));
    canvas_active_ = false;
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

esp_err_t FaceController::SetIdleMood(const char* name) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    const FaceEntry* face = FindFace(name);
    const colorface::Look* color_look = face == nullptr ? ColorLook(name) : nullptr;
    if (face == nullptr && color_look == nullptr) return ESP_ERR_NOT_FOUND;
    Request request = {};
    request.type = RequestType::SetFace;
    request.mode = FaceAnimationMode::Loop;
    strlcpy(request.name, face != nullptr ? face->name : colorface::LookName(color_look),
            sizeof(request.name));
    canvas_active_ = false;
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

esp_err_t FaceController::EnterIdle() {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    Request request = {};
    request.type = RequestType::Idle;
    canvas_active_ = false;
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

esp_err_t FaceController::ShowPasskey(uint32_t passkey) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    Request request = {};
    request.type = RequestType::Passkey;
    snprintf(request.name, sizeof(request.name), "%06lu",
             static_cast<unsigned long>(passkey % 1000000));
    canvas_active_ = false;
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

esp_err_t FaceController::ShowNotice(const uint8_t* bitmap, uint32_t duration_ms) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    if (bitmap == nullptr) return ESP_ERR_INVALID_ARG;
    external_seq_.fetch_add(1);
    {
        std::lock_guard<std::mutex> lock(notice_mutex_);
        memcpy(notice_.data(), bitmap, notice_.size());
    }
    Request request = {};
    request.type = RequestType::Notice;
    request.duration_ms = duration_ms;
    canvas_active_ = false;
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

esp_err_t FaceController::ClearCanvas(uint32_t background) {
    {
        std::lock_guard<std::mutex> lock(canvas_mutex_);
        canvas_.fill(background);
        canvas_background_ = background;
    }
    return RequestCanvas(0);
}

esp_err_t FaceController::PaintCanvas(uint32_t rgb, const uint8_t* cells, size_t count) {
    if (cells == nullptr) return ESP_ERR_INVALID_ARG;
    {
        std::lock_guard<std::mutex> lock(canvas_mutex_);
        for (size_t i = 0; i < count; ++i) canvas_[cells[i]] = rgb;
    }
    return RequestCanvas(0);
}

esp_err_t FaceController::ShowCanvas(uint32_t duration_ms) {
    return RequestCanvas(duration_ms);
}

esp_err_t FaceController::CloseCanvas() {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    return canvas_active_ ? EnterIdle() : ESP_OK;
}

esp_err_t FaceController::HoldScreen(const char* name) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    if (name == nullptr) return ESP_ERR_INVALID_ARG;
    Request request = {};
    request.type = RequestType::Hold;
    strlcpy(request.name, name, sizeof(request.name));
    canvas_active_ = false;
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

// duration_ms 0 holds the canvas until the next request.
esp_err_t FaceController::RequestCanvas(uint32_t duration_ms) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    Request request = {};
    request.type = RequestType::Canvas;
    request.duration_ms = duration_ms;
    canvas_active_ = true;
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

const char* FaceController::CurrentFaceName() const {
    return current_name_.load();
}

void FaceController::TaskEntry(void* context) {
    static_cast<FaceController*>(context)->TaskLoop();
}

void FaceController::TaskLoop() {
    const FaceEntry* face = nullptr;
    const colorface::Look* look = nullptr;
    FaceAnimationMode mode = FaceAnimationMode::Loop;
    uint8_t frame = 0;
    int direction = 1;
    bool idle = true;
    bool idle_blink = false;
    bool showing_clock = false;
    // A notice, canvas or passkey owns the screen.
    bool held = false;
    bool notice = false;
    // The next colour frame must repaint the whole panel.
    bool full_redraw = true;
    TickType_t notice_end = 0;
    TickType_t next_blink = 0;

    auto show_clock = [&]() {
        face = nullptr;
        look = nullptr;
        idle = false;
        idle_blink = false;
        held = false;
        showing_clock = true;
        full_redraw = true;
        last_frame_us_ = 0;
        clock_face_.Reset();
    };
    auto show_face = [&](const FaceEntry* next, bool next_idle, FaceAnimationMode next_mode) {
        if (next_idle && clock_mode_.load() && style_.load() == FaceStyle::Color) {
            show_clock();
            return;
        }
        showing_clock = false;
        face = next != nullptr ? next : FallbackFace();
        idle = next_idle;
        idle_blink = false;
        held = false;
        mode = next_mode;
        frame = 0;
        direction = 1;
        next_blink = xTaskGetTickCount() + pdMS_TO_TICKS(2000 + esp_random() % 3001);
        const colorface::Look* next_look = face != nullptr ? ColorLook(face->name) : nullptr;
        if (next_look != nullptr && look == nullptr) full_redraw = true;
        look = next_look;
        if (look != nullptr) animator_.SetLook(look);
    };
    auto hold = [&](const char* name) {
        current_name_.store(name);
        face = nullptr;
        look = nullptr;
        showing_clock = false;
        held = true;
        idle = false;
        idle_blink = false;
        full_redraw = true;
    };
    show_face(FindFace("idle"), true, FaceAnimationMode::Loop);

    while (true) {
        uint32_t delay_ms = 250;
        if (showing_clock) {
            const int64_t start = esp_timer_get_time();
            DrawClockFrame();
            current_name_.store("clock");
            const int64_t rest_us = kColorFramePeriodUs - (esp_timer_get_time() - start);
            delay_ms = std::max<uint32_t>(kColorMinRestMs,
                                          static_cast<uint32_t>(std::max<int64_t>(0, rest_us) / 1000));
        } else if (look != nullptr) {
            const int64_t start = esp_timer_get_time();
            DrawColorFrame(full_redraw);
            full_redraw = false;
            current_name_.store(face->name);
            const int64_t rest_us = kColorFramePeriodUs - (esp_timer_get_time() - start);
            delay_ms = std::max<uint32_t>(kColorMinRestMs,
                                          static_cast<uint32_t>(std::max<int64_t>(0, rest_us) / 1000));
        } else if (face != nullptr) {
            if (face->frames[frame] != nullptr) {
                ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawImage2CppBitmap(face->frames[frame]));
                current_name_.store(face->name);
            }
            delay_ms = FrameDelayMs(*face);
        }

        Request request = {};
        if (xQueueReceive(queue_, &request, pdMS_TO_TICKS(delay_ms)) == pdTRUE) {
            if (request.type == RequestType::Restyle) {
                // Held screens keep showing; the next face uses the new style.
                if (!held && face != nullptr) {
                    const colorface::Look* next_look = ColorLook(face->name);
                    if (next_look != nullptr && look == nullptr) full_redraw = true;
                    look = next_look;
                    if (look != nullptr) animator_.SetLook(look);
                    frame = 0;
                }
                continue;
            }
            notice = false;
            if (request.type == RequestType::Notice) {
                {
                    std::lock_guard<std::mutex> lock(notice_mutex_);
                    ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawImage2CppBitmap(notice_.data()));
                }
                hold("notice");
                notice = true;
                notice_end = xTaskGetTickCount() + pdMS_TO_TICKS(request.duration_ms);
                continue;
            }
            if (request.type == RequestType::Canvas) {
                // Copied first so the BLE task can paint while this draws.
                std::array<uint32_t, OledDisplay::kCanvasCells> cells;
                uint32_t background;
                {
                    std::lock_guard<std::mutex> lock(canvas_mutex_);
                    cells = canvas_;
                    background = canvas_background_;
                }
                ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawCanvas(cells.data(), background));
                hold("canvas");
                // Timed like a notice once the drawing is finished.
                notice = request.duration_ms > 0;
                notice_end = xTaskGetTickCount() + pdMS_TO_TICKS(request.duration_ms);
                continue;
            }
            if (request.type == RequestType::Passkey) {
                // Hold the passkey (no animation) until the next request.
                ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawDigits(request.name));
                hold("passkey");
                continue;
            }
            if (request.type == RequestType::Hold) {
                // Copy into a member buffer: request.name is loop-local and
                // cleared on the next iteration.
                strlcpy(hold_name_, request.name, sizeof(hold_name_));
                hold(hold_name_);
                continue;
            }
            if (request.type == RequestType::Clock) {
                show_clock();
                continue;
            }
            const bool next_idle = request.type == RequestType::Idle;
            show_face(next_idle ? FindFace("idle") : FindFace(request.name), next_idle,
                      request.mode);
            continue;
        }

        if (notice && static_cast<int32_t>(xTaskGetTickCount() - notice_end) >= 0) {
            notice = false;
            canvas_active_ = false;
            show_face(FindFace("idle"), true, FaceAnimationMode::Loop);
            continue;
        }

        // Colour faces and clock animate on their own.
        if (showing_clock || look != nullptr) continue;

        if (idle && !idle_blink && xTaskGetTickCount() >= next_blink) {
            const FaceEntry* blink = FindFace("idle_blink");
            if (blink != nullptr) {
                face = blink;
                frame = 0;
                direction = 1;
                mode = FaceAnimationMode::Once;
                idle_blink = true;
                continue;
            }
            next_blink = xTaskGetTickCount() + pdMS_TO_TICKS(3000);
        }

        if (face == nullptr) continue;
        const uint8_t count = FrameCount(*face);
        if (count <= 1) continue;

        if (mode == FaceAnimationMode::Loop) {
            frame = static_cast<uint8_t>((frame + 1) % count);
        } else if (mode == FaceAnimationMode::Once) {
            if (frame + 1 < count) {
                ++frame;
            } else if (idle_blink) {
                face = FindFace("idle");
                if (face == nullptr) face = FallbackFace();
                frame = 0;
                mode = FaceAnimationMode::Loop;
                idle_blink = false;
                next_blink = xTaskGetTickCount() + pdMS_TO_TICKS(2000 + esp_random() % 3001);
            }
        } else {
            int next = static_cast<int>(frame) + direction;
            if (next >= count || next < 0) {
                direction = -direction;
                next = static_cast<int>(frame) + direction;
            }
            frame = static_cast<uint8_t>(std::max(0, next));
        }
    }
}

}  // namespace sesame
