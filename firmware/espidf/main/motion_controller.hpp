#pragma once

#include <atomic>
#include <cstdint>
#include <initializer_list>

#include "face_controller.hpp"
#include "servo_controller.hpp"

extern "C" {
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
}

namespace sesame {

class ArtStore;

enum class MotionCommand : uint8_t {
    Stop,
    Rest,
    Stand,
    Forward,
    Backward,
    Left,
    Right,
    Wave,
    Dance,
    Swim,
    Point,
    Pushup,
    Bow,
    Cute,
    Freaky,
    Worm,
    Shake,
    Shrug,
    Dead,
    Crab,
    SetJoint,
    SetAll,
    Disable,
    // Small back-and-forth swing of one joint so a person can confirm it moves.
    TestJoint,
};

struct MotionRequest {
    MotionCommand command = MotionCommand::Stop;
    Joint joint = Joint::R1;
    int16_t angle = 90;
    char face_override[32] = {};
    // Leave the screen alone (e.g. while it shows a notice).
    bool keep_face = false;
    // Gait cycles for forward/backward/left/right: 0 uses the configured
    // count, kWalkUntilStopped walks until another command interrupts it.
    uint8_t walk_cycles = 0;
    static constexpr uint8_t kWalkUntilStopped = 0xff;
};

class MotionController {
    // Host tool (tools/motion_timeline) that records each command's servo
    // timeline for the App's 3D motion simulation.
    friend class MotionTimelineRecorder;

public:
    MotionController(ServoController& servos, FaceController& faces,
                     ArtStore* art_store = nullptr)
        : servos_(servos), faces_(faces), art_store_(art_store) {}

    esp_err_t Start();
    // ESP_ERR_NOT_ALLOWED while the power lock holds (only Stop and Disable
    // pass). Any external command leaves roam mode.
    esp_err_t Submit(const MotionRequest& request);
    // Autonomous roam mode: randomly strolls and performs playful motions on
    // the ESP32 itself, continuing even if BLE disconnects.
    esp_err_t SetRoam(bool enabled);
    bool roam() const { return roam_.load(); }
    // Set by PowerMonitor when the battery is too low to move. Does not clear
    // the persisted roam preference; roam pauses while locked and resumes once
    // power recovers.
    void SetPowerLock(bool locked) { power_locked_.store(locked); }
    bool power_locked() const { return power_locked_.load(); }
    const char* CurrentCommandName() const;
    void SetTiming(uint32_t frame_delay_ms, uint8_t walk_cycles,
                   uint32_t servo_stagger_ms);
    uint32_t frame_delay_ms() const { return frame_delay_ms_.load(); }
    uint8_t walk_cycles() const { return walk_cycles_.load(); }
    uint32_t servo_stagger_ms() const { return servo_stagger_ms_.load(); }

private:
    struct JointTarget {
        Joint joint;
        int angle;
    };

    static void TaskEntry(void* context);
    void TaskLoop();
    void RunRoamStep(MotionCommand* last_command, uint8_t* last_art);
    bool ShouldAbortRoam() const;
    void Execute(const MotionRequest& request);
    uint8_t WalkCycles(const MotionRequest& request) const;
    // Gait and gesture frames jump (staggered) so their timing stays as
    // designed; `ease` glides known joints there for untimed pose changes.
    bool Set(std::initializer_list<JointTarget> targets, bool ease = false);
    bool DelayInterruptible(uint32_t duration_ms);
    bool Rest();
    bool Stand();
    void WalkForward(uint8_t cycles);
    void WalkBackward(uint8_t cycles);
    void CreepWalk(uint8_t cycles, bool forward);
    void TurnLeft(uint8_t cycles);
    void TurnRight(uint8_t cycles);
    void CreepTurn(uint8_t cycles, bool left);
    void Wave();
    void Dance();
    void Swim();
    void Point();
    void Pushup();
    void Bow();
    void Cute();
    void Freaky();
    void Worm();
    void Shake();
    void Shrug();
    void Dead();
    void Crab();
    void TestJoint(Joint joint);
    void FinishLocomotion();
    void SetCommandFace(MotionCommand command);

    ServoController& servos_;
    FaceController& faces_;
    ArtStore* art_store_ = nullptr;
    QueueHandle_t queue_ = nullptr;
    TaskHandle_t task_ = nullptr;
    volatile MotionCommand current_command_ = MotionCommand::Stop;
    std::atomic<uint32_t> frame_delay_ms_{100};
    std::atomic<uint32_t> servo_stagger_ms_{20};
    std::atomic<uint8_t> walk_cycles_{10};
    std::atomic<bool> power_locked_{false};
    std::atomic<bool> roam_{false};
};

const char* MotionCommandName(MotionCommand command);
bool ParseMotionCommand(const char* text, MotionCommand* command);

}  // namespace sesame
