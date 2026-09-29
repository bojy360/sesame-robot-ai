#include "gimbal_controller.hpp"

#include "json_fields.hpp"

#include <algorithm>
#include <cmath>

extern "C" {
#include "esp_log.h"
#include "esp_timer.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_gimbal";
// One update per 20 ms servo PWM period; faster updates cannot move the servo.
constexpr uint32_t kPeriodMs = 20;
constexpr float kPeriodS = kPeriodMs / 1000.0f;
// Reaches 60 deg/s in 75 ms and stops from it within about 2 degrees.
constexpr float kAccelDps2 = 800.0f;
constexpr float kCenter = 90.0f;
constexpr float kArrived = 0.05f;

class MutexLock {
public:
    explicit MutexLock(SemaphoreHandle_t mutex) : mutex_(mutex) {
        locked_ = mutex_ != nullptr && xSemaphoreTake(mutex_, portMAX_DELAY) == pdTRUE;
    }
    ~MutexLock() {
        if (locked_) xSemaphoreGive(mutex_);
    }
    bool locked() const { return locked_; }

private:
    SemaphoreHandle_t mutex_;
    bool locked_ = false;
};

float Approach(float value, float goal, float step) {
    return value < goal ? std::min(value + step, goal) : std::max(value - step, goal);
}

}  // namespace

esp_err_t GimbalController::Start() {
    if (!servos_.ready()) return ESP_ERR_INVALID_STATE;
    mutex_ = xSemaphoreCreateMutex();
    if (mutex_ == nullptr) return ESP_ERR_NO_MEM;
    if (xTaskCreate(TaskEntry, "gimbal", 3072, this, 5, &task_) != pdPASS) {
        return ESP_ERR_NO_MEM;
    }
    return ESP_OK;
}

void GimbalController::TaskEntry(void* context) {
    static_cast<GimbalController*>(context)->TaskLoop();
}

void GimbalController::EnsureOn(AxisState& state) {
    if (state.on) return;
    state = AxisState{};
    state.on = true;
}

esp_err_t GimbalController::SetTarget(GimbalAxis axis, float angle, bool track) {
    const size_t index = static_cast<size_t>(axis);
    if (task_ == nullptr) return ESP_ERR_INVALID_STATE;
    if (index >= kGimbalAxisCount) return ESP_ERR_INVALID_ARG;
    float min_angle = 0;
    float max_angle = 180;
    ServoController::GimbalLimits(axis, &min_angle, &max_angle);
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
    AxisState& state = axes_[index];
    EnsureOn(state);
    state.velocity_mode = false;
    state.tracking = track;
    state.target = std::clamp(angle, min_angle, max_angle);
    return ESP_OK;
}

esp_err_t GimbalController::Nudge(GimbalAxis axis, float delta) {
    const size_t index = static_cast<size_t>(axis);
    if (index >= kGimbalAxisCount) return ESP_ERR_INVALID_ARG;
    float base = kCenter;
    {
        MutexLock lock(mutex_);
        if (!lock.locked()) return ESP_ERR_TIMEOUT;
        const AxisState& state = axes_[index];
        if (state.on) base = state.velocity_mode ? state.position : state.target;
    }
    return SetTarget(axis, base + delta);
}

esp_err_t GimbalController::SetVelocity(GimbalAxis axis, float dps) {
    const size_t index = static_cast<size_t>(axis);
    if (task_ == nullptr) return ESP_ERR_INVALID_STATE;
    if (index >= kGimbalAxisCount) return ESP_ERR_INVALID_ARG;
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
    AxisState& state = axes_[index];
    // A stop for an axis that is off must not switch it on.
    if (!state.on && dps == 0) return ESP_OK;
    EnsureOn(state);
    state.velocity_mode = true;
    state.velocity = std::clamp(dps, -kMaxSpeedDps, kMaxSpeedDps);
    state.deadline_us = esp_timer_get_time() + kVelocityTimeoutMs * 1000LL;
    return ESP_OK;
}

void GimbalController::Halt() {
    for (size_t i = 0; i < kGimbalAxisCount; ++i) {
        SetVelocity(static_cast<GimbalAxis>(i), 0);
    }
}

esp_err_t GimbalController::Off() {
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
    for (AxisState& state : axes_) state = AxisState{};
    return servos_.DisableGimbal();
}

int GimbalController::Angle(GimbalAxis axis) const {
    return servos_.GimbalAngle(axis);
}

const char* GimbalController::ApplyJson(const char* json) {
    // Per axis, an absolute angle wins over a relative step, which wins over
    // a speed; `track` marks absolute angles as a stream to follow closely.
    constexpr int kMaxStep = 30;
    constexpr int kMaxSpeed = static_cast<int>(kMaxSpeedDps);
    constexpr const char* kFields[kGimbalAxisCount][3] = {
        {"pan", "dpan", "vpan"}, {"tilt", "dtilt", "vtilt"}};
    if (task_ == nullptr) return "driver_unavailable";
    uint32_t track = 0;
    ExtractJsonUint(json, "track", &track);
    for (size_t i = 0; i < kGimbalAxisCount; ++i) {
        const auto axis = static_cast<GimbalAxis>(i);
        uint32_t angle = 0;
        int32_t value = 0;
        esp_err_t error = ESP_OK;
        if (ExtractJsonUint(json, kFields[i][0], &angle)) {
            if (angle > 180) return "bad_request";
            error = SetTarget(axis, static_cast<float>(angle), track != 0);
        } else if (ExtractJsonInt(json, kFields[i][1], &value)) {
            if (value < -kMaxStep || value > kMaxStep) return "bad_request";
            error = Nudge(axis, static_cast<float>(value));
        } else if (ExtractJsonInt(json, kFields[i][2], &value)) {
            if (value < -kMaxSpeed || value > kMaxSpeed) return "bad_request";
            error = SetVelocity(axis, static_cast<float>(value));
        }
        if (error != ESP_OK) return "driver_unavailable";
    }
    return nullptr;
}

void GimbalController::TaskLoop() {
    TickType_t wake = xTaskGetTickCount();
    std::array<float, kGimbalAxisCount> written{};
    written.fill(-1);
    while (true) {
        vTaskDelayUntil(&wake, pdMS_TO_TICKS(kPeriodMs));
        // Writes happen under the lock so Off() cannot be undone by a
        // position computed just before it (lock order: gimbal, then servo).
        MutexLock lock(mutex_);
        if (!lock.locked()) continue;
        std::array<float, kGimbalAxisCount> outputs{};
        outputs.fill(-1);
        {
            const int64_t now = esp_timer_get_time();
            for (size_t i = 0; i < kGimbalAxisCount; ++i) {
                AxisState& state = axes_[i];
                if (!state.on) continue;
                float min_angle = 0;
                float max_angle = 180;
                ServoController::GimbalLimits(static_cast<GimbalAxis>(i), &min_angle,
                                              &max_angle);
                if (!state.velocity_mode && state.tracking) {
                    // First-order follow: smooths 1 degree target steps sent
                    // at ~25 Hz into continuous motion with little lag.
                    static const float kAlpha = 1.0f - std::exp(-kPeriodS / kTrackTimeConstantS);
                    constexpr float kMaxStep = kTrackMaxSpeedDps * kPeriodS;
                    float step = (state.target - state.position) * kAlpha;
                    if (std::fabs(state.target - state.position) < kArrived) {
                        step = state.target - state.position;
                    }
                    step = std::clamp(step, -kMaxStep, kMaxStep);
                    state.position = std::clamp(state.position + step, min_angle, max_angle);
                    // Kept so a following velocity or stop command ramps
                    // down from the current speed.
                    state.speed = step / kPeriodS;
                    outputs[i] = state.position;
                    continue;
                }
                float goal_speed = 0;
                if (state.velocity_mode) {
                    if (now < state.deadline_us) goal_speed = state.velocity;
                } else {
                    // Brake early enough to stop on the target without overshoot.
                    const float distance = state.target - state.position;
                    const float brake = std::sqrt(2 * kAccelDps2 * std::fabs(distance));
                    goal_speed = std::copysign(std::min(kMoveSpeedDps, brake), distance);
                    if (std::fabs(distance) < kArrived) goal_speed = 0;
                }
                state.speed = Approach(state.speed, goal_speed, kAccelDps2 * kPeriodS);
                float next = state.position + state.speed * kPeriodS;
                if (!state.velocity_mode &&
                    (std::fabs(state.target - next) < kArrived ||
                     (state.target - state.position) * (state.target - next) < 0)) {
                    next = state.target;
                    state.speed = 0;
                }
                if (next <= min_angle || next >= max_angle) {
                    next = std::clamp(next, min_angle, max_angle);
                    state.speed = 0;
                }
                state.position = next;
                // A finished velocity move holds where it stopped.
                if (state.velocity_mode && goal_speed == 0 && state.speed == 0) {
                    state.velocity_mode = false;
                    state.target = state.position;
                }
                outputs[i] = state.position;
            }
        }
        for (size_t i = 0; i < kGimbalAxisCount; ++i) {
            if (outputs[i] < 0) {
                written[i] = -1;
                continue;
            }
            if (outputs[i] == written[i]) continue;
            const esp_err_t error = servos_.SetGimbal(static_cast<GimbalAxis>(i), outputs[i]);
            if (error == ESP_OK) {
                written[i] = outputs[i];
            } else {
                ESP_LOGW(kLogTag, "set axis %u: %s", static_cast<unsigned>(i),
                         esp_err_to_name(error));
            }
        }
    }
}

}  // namespace sesame
