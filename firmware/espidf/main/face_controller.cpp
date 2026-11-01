#include "face_controller.hpp"

#include <algorithm>
#include <cstdio>
#include <cstring>

#include "../../face-bitmaps.h"

extern "C" {
#include "esp_log.h"
#include "esp_random.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_face";
constexpr uint8_t kMaxFrames = 6;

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

esp_err_t FaceController::Start() {
    esp_err_t error = display_.Initialize();
    if (error != ESP_OK) {
        ESP_LOGE(kLogTag, "OLED disabled: %s", esp_err_to_name(error));
        return error;
    }
    queue_ = xQueueCreate(1, sizeof(Request));
    if (queue_ == nullptr) return ESP_ERR_NO_MEM;
    if (xTaskCreate(TaskEntry, "sesame_face", 6144, this, 5, &task_) != pdPASS) {
        vQueueDelete(queue_);
        queue_ = nullptr;
        return ESP_ERR_NO_MEM;
    }
    return EnterIdle();
}

bool FaceController::HasFace(const char* name) const {
    return FindFace(name) != nullptr;
}

esp_err_t FaceController::SetFace(const char* name, FaceAnimationMode mode) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    const FaceEntry* face = FindFace(name);
    if (face == nullptr) return ESP_ERR_NOT_FOUND;
    Request request = {};
    request.type = RequestType::SetFace;
    request.mode = mode;
    strlcpy(request.name, face->name, sizeof(request.name));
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
    const FaceEntry* face = FallbackFace();
    FaceAnimationMode mode = FaceAnimationMode::Loop;
    uint8_t frame = 0;
    int direction = 1;
    bool idle = true;
    bool idle_blink = false;
    bool notice = false;
    TickType_t notice_end = 0;
    TickType_t next_blink = xTaskGetTickCount() + pdMS_TO_TICKS(2000);

    while (true) {
        if (face != nullptr && face->frames[frame] != nullptr) {
            ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawImage2CppBitmap(face->frames[frame]));
            current_name_.store(face->name);
        }

        const uint32_t delay_ms = face == nullptr ? 250 : FrameDelayMs(*face);
        Request request = {};
        if (xQueueReceive(queue_, &request, pdMS_TO_TICKS(delay_ms)) == pdTRUE) {
            notice = false;
            if (request.type == RequestType::Notice) {
                {
                    std::lock_guard<std::mutex> lock(notice_mutex_);
                    ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawImage2CppBitmap(notice_.data()));
                }
                current_name_.store("notice");
                face = nullptr;
                idle = false;
                idle_blink = false;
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
                current_name_.store("canvas");
                face = nullptr;
                idle = false;
                idle_blink = false;
                // Timed like a notice once the drawing is finished.
                notice = request.duration_ms > 0;
                notice_end = xTaskGetTickCount() + pdMS_TO_TICKS(request.duration_ms);
                continue;
            }
            if (request.type == RequestType::Passkey) {
                // Hold the passkey (no animation) until the next request.
                ESP_ERROR_CHECK_WITHOUT_ABORT(display_.DrawDigits(request.name));
                current_name_.store("passkey");
                face = nullptr;
                idle = false;
                idle_blink = false;
                continue;
            }
            idle = request.type == RequestType::Idle;
            idle_blink = false;
            mode = request.mode;
            face = idle ? FindFace("idle") : FindFace(request.name);
            if (face == nullptr) face = FallbackFace();
            frame = 0;
            direction = 1;
            next_blink = xTaskGetTickCount() + pdMS_TO_TICKS(2000 + esp_random() % 3001);
            continue;
        }

        if (notice && static_cast<int32_t>(xTaskGetTickCount() - notice_end) >= 0) {
            notice = false;
            canvas_active_ = false;
            idle = true;
            face = FindFace("idle");
            if (face == nullptr) face = FallbackFace();
            frame = 0;
            mode = FaceAnimationMode::Loop;
            next_blink = xTaskGetTickCount() + pdMS_TO_TICKS(2000 + esp_random() % 3001);
            continue;
        }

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
