#pragma once

#include <array>
#include <cstdint>

#include "servo_controller.hpp"

extern "C" {
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
}

namespace sesame {

// Smooth camera gimbal motion. A 50 Hz task (one servo PWM period per
// update) moves each axis toward its target, or at a commanded speed, with
// limited acceleration and sub-degree resolution, so holding an App arrow
// turns the camera evenly instead of in BLE-paced jumps.
class GimbalController {
public:
    // Speed used to reach absolute targets and relative steps.
    static constexpr float kMoveSpeedDps = 120.0f;
    // Largest speed accepted from SetVelocity.
    static constexpr float kMaxSpeedDps = 180.0f;
    // A velocity command expires this long after the last one, so a lost
    // release (or link) stops the gimbal instead of driving it to the stop.
    static constexpr uint32_t kVelocityTimeoutMs = 500;
    // Tracking: filter time constant and speed limit.
    static constexpr float kTrackTimeConstantS = 0.06f;
    static constexpr float kTrackMaxSpeedDps = 360.0f;

    explicit GimbalController(ServoController& servos) : servos_(servos) {}

    esp_err_t Start();
    // Moves smoothly to `angle`, clamped to the axis limits. With `track`,
    // follows a stream of targets (e.g. head tracking) closely through a
    // short low-pass filter instead of the slower move profile.
    esp_err_t SetTarget(GimbalAxis axis, float angle, bool track = false);
    // Moves `delta` degrees from the current target (90 if the axis is off).
    esp_err_t Nudge(GimbalAxis axis, float delta);
    // Turns at `dps` degrees/second (positive: left/up) until the next
    // command, the axis limit, or kVelocityTimeoutMs without a refresh.
    esp_err_t SetVelocity(GimbalAxis axis, float dps);
    // Stops both axes where they are.
    void Halt();
    esp_err_t Off();
    // Rounded commanded angle, or -1 while the output is off.
    int Angle(GimbalAxis axis) const;
    // Applies a `gimbal` request (docs/ble-protocol.md), shared by BLE and
    // HTTP: returns nullptr on success, else the protocol error code.
    const char* ApplyJson(const char* json);

private:
    struct AxisState {
        bool on = false;
        bool velocity_mode = false;
        bool tracking = false;
        float position = 90.0f;
        float target = 90.0f;
        float velocity = 0.0f;  // Commanded speed in velocity mode.
        float speed = 0.0f;     // Actual, acceleration-limited speed.
        int64_t deadline_us = 0;
    };

    static void TaskEntry(void* context);
    void TaskLoop();
    // Starts an axis that is off at the 90 degree center.
    void EnsureOn(AxisState& state);

    ServoController& servos_;
    mutable SemaphoreHandle_t mutex_ = nullptr;
    TaskHandle_t task_ = nullptr;
    std::array<AxisState, kGimbalAxisCount> axes_{};
};

}  // namespace sesame
