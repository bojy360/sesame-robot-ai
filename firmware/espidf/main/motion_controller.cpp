#include "motion_controller.hpp"

#ifdef ESP_PLATFORM
#include "art_store.hpp"
#endif

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <cstring>

extern "C" {
#include "esp_check.h"
#include "esp_log.h"
#ifdef ESP_PLATFORM
#include "esp_random.h"
#include "nvs.h"
#endif
#include "sdkconfig.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_motion";
// Peak joint speed for eased pose changes; 0 jumps straight to the target.
constexpr uint32_t kServoMaxSpeedDps = CONFIG_SESAME_SERVO_MAX_SPEED_DPS;
// One step per 20 ms servo PWM period; faster updates cannot move the servo.
constexpr uint32_t kServoStepMs = 20;

// Safe logical hip ranges measured on the widened Sesame top cover & inner frame
// (Sesame小蛛机器人-PCB无云台.aimech):
//   R1: top cover hit at 89 deg, inner frame hit at 154 deg -> [96, 150]
//   R2: top cover hit at 91 deg, inner frame hit at  29 deg -> [34,  84]
//   L1: top cover hit at 91 deg, inner frame hit at  26 deg -> [30,  84]
//   L2: top cover hit at 89 deg, inner frame hit at 151 deg -> [96, 146]
// Leaves >= 4 deg clearance to avoid stalling MG90S servos against the shell.
constexpr int kR1Min = 96, kR1Max = 150;
constexpr int kR2Min = 34, kR2Max = 84;
constexpr int kL1Min = 30, kL1Max = 84;
constexpr int kL2Min = 96, kL2Max = 146;

constexpr int SafeMinAngle(Joint joint) {
    switch (joint) {
        case Joint::R1: return kR1Min;
        case Joint::R2: return kR2Min;
        case Joint::L1: return kL1Min;
        case Joint::L2: return kL2Min;
        default: return 0;
    }
}

constexpr int SafeMaxAngle(Joint joint) {
    switch (joint) {
        case Joint::R1: return kR1Max;
        case Joint::R2: return kR2Max;
        case Joint::L1: return kL1Max;
        case Joint::L2: return kL2Max;
        default: return 180;
    }
}

constexpr int ClampJointAngle(Joint joint, int angle) {
    return std::clamp(angle, SafeMinAngle(joint), SafeMaxAngle(joint));
}

uint32_t NextRandom() {
#ifdef ESP_PLATFORM
    return esp_random();
#else
    return static_cast<uint32_t>(std::rand());
#endif
}

#ifdef ESP_PLATFORM
constexpr char kNvsNamespace[] = "sesame_motion";
constexpr char kNvsRoamKey[] = "roam";

bool LoadRoamSetting() {
    nvs_handle_t nvs;
    if (nvs_open(kNvsNamespace, NVS_READONLY, &nvs) != ESP_OK) return false;
    uint8_t saved = 0;
    const bool enabled = nvs_get_u8(nvs, kNvsRoamKey, &saved) == ESP_OK && saved == 1;
    nvs_close(nvs);
    return enabled;
}

void SaveRoamSetting(bool enabled) {
    nvs_handle_t nvs;
    esp_err_t error = nvs_open(kNvsNamespace, NVS_READWRITE, &nvs);
    if (error == ESP_OK) {
        error = nvs_set_u8(nvs, kNvsRoamKey, enabled ? 1 : 0);
        if (error == ESP_OK) error = nvs_commit(nvs);
        nvs_close(nvs);
    }
    if (error != ESP_OK) {
        ESP_LOGW(kLogTag, "roam setting not saved: %s", esp_err_to_name(error));
    }
}
#else
bool LoadRoamSetting() { return false; }
void SaveRoamSetting(bool) {}
#endif

}  // namespace

const char* MotionCommandName(MotionCommand command) {
    switch (command) {
        case MotionCommand::Stop: return "stop";
        case MotionCommand::Rest: return "rest";
        case MotionCommand::Stand: return "stand";
        case MotionCommand::Forward: return "forward";
        case MotionCommand::Backward: return "backward";
        case MotionCommand::Left: return "left";
        case MotionCommand::Right: return "right";
        case MotionCommand::Wave: return "wave";
        case MotionCommand::Dance: return "dance";
        case MotionCommand::Swim: return "swim";
        case MotionCommand::Point: return "point";
        case MotionCommand::Pushup: return "pushup";
        case MotionCommand::Bow: return "bow";
        case MotionCommand::Cute: return "cute";
        case MotionCommand::Freaky: return "freaky";
        case MotionCommand::Worm: return "worm";
        case MotionCommand::Shake: return "shake";
        case MotionCommand::Shrug: return "shrug";
        case MotionCommand::Dead: return "dead";
        case MotionCommand::Crab: return "crab";
        case MotionCommand::SetJoint: return "set-joint";
        case MotionCommand::SetAll: return "set-all";
        case MotionCommand::Disable: return "disable";
        case MotionCommand::TestJoint: return "test-joint";
    }
    return "unknown";
}

bool ParseMotionCommand(const char* text, MotionCommand* command) {
    if (text == nullptr || command == nullptr) return false;
    struct Entry { const char* name; MotionCommand command; };
    static constexpr Entry entries[] = {
        {"stop", MotionCommand::Stop}, {"rest", MotionCommand::Rest},
        {"stand", MotionCommand::Stand}, {"forward", MotionCommand::Forward},
        {"backward", MotionCommand::Backward}, {"left", MotionCommand::Left},
        {"right", MotionCommand::Right}, {"off", MotionCommand::Disable},
        {"wave", MotionCommand::Wave}, {"dance", MotionCommand::Dance},
        {"swim", MotionCommand::Swim}, {"point", MotionCommand::Point},
        {"pushup", MotionCommand::Pushup}, {"bow", MotionCommand::Bow},
        {"cute", MotionCommand::Cute}, {"freaky", MotionCommand::Freaky},
        {"worm", MotionCommand::Worm}, {"shake", MotionCommand::Shake},
        {"shrug", MotionCommand::Shrug}, {"dead", MotionCommand::Dead},
        {"crab", MotionCommand::Crab},
    };
    for (const Entry& entry : entries) {
        if (strcasecmp(text, entry.name) == 0) {
            *command = entry.command;
            return true;
        }
    }
    return false;
}

esp_err_t MotionController::Start() {
    roam_.store(LoadRoamSetting());
    queue_ = xQueueCreate(1, sizeof(MotionRequest));
    if (queue_ == nullptr) return ESP_ERR_NO_MEM;
    if (xTaskCreate(TaskEntry, "sesame_motion", 6144, this, 6, &task_) != pdPASS) {
        vQueueDelete(queue_);
        queue_ = nullptr;
        return ESP_ERR_NO_MEM;
    }
    if (roam_.load()) {
        ESP_LOGI(kLogTag, "motion task started; roam mode restored from NVS");
    } else {
        ESP_LOGI(kLogTag, "motion task started; outputs remain disabled until a command arrives");
    }
    return ESP_OK;
}

esp_err_t MotionController::Submit(const MotionRequest& request) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    if (power_locked_.load() && request.command != MotionCommand::Stop &&
        request.command != MotionCommand::Disable) {
        return ESP_ERR_NOT_ALLOWED;
    }
    if (!power_locked_.load()) roam_.store(false);
    return xQueueOverwrite(queue_, &request) == pdTRUE ? ESP_OK : ESP_FAIL;
}

esp_err_t MotionController::SetRoam(bool enabled) {
    if (queue_ == nullptr) return ESP_ERR_INVALID_STATE;
    if (enabled && power_locked_.load()) return ESP_ERR_NOT_ALLOWED;
    SaveRoamSetting(enabled);
    roam_.store(enabled);
    if (!enabled) {
        const MotionRequest stop = {MotionCommand::Stop, Joint::R1, 90};
        return xQueueOverwrite(queue_, &stop) == pdTRUE ? ESP_OK : ESP_FAIL;
    }
    ESP_LOGI(kLogTag, "roam mode enabled");
    return ESP_OK;
}

void MotionController::SetTiming(uint32_t frame_delay_ms, uint8_t walk_cycles,
                                 uint32_t servo_stagger_ms) {
    frame_delay_ms_.store(frame_delay_ms);
    walk_cycles_.store(walk_cycles);
    servo_stagger_ms_.store(servo_stagger_ms);
}

const char* MotionController::CurrentCommandName() const {
    return MotionCommandName(current_command_);
}

void MotionController::TaskEntry(void* context) {
    static_cast<MotionController*>(context)->TaskLoop();
}

void MotionController::TaskLoop() {
    MotionRequest request;
    MotionCommand last_roam = MotionCommand::Stop;
    uint8_t last_art = 0xFF;
    // When restored from NVS on boot, give power monitor and peripherals a
    // moment to settle before the first autonomous motion.
    if (roam_.load()) {
        DelayInterruptible(1500);
    }

#ifdef ESP_PLATFORM
    TickType_t last_active = xTaskGetTickCount();
    TickType_t next_idle_event =
        last_active + pdMS_TO_TICKS(18000 + (NextRandom() % 22000));
    TickType_t last_idle_art = 0;
    uint32_t last_face_seq = faces_.external_seq();
    uint8_t nap_stage = 0;  // 0 = awake, 1 = sleepy, 2 = napping (rest/Zzz)
    uint8_t last_idle_mood = 0xFF;

    auto reset_idle_activity = [&]() {
        const TickType_t now = xTaskGetTickCount();
        last_active = now;
        next_idle_event = now + pdMS_TO_TICKS(18000 + (NextRandom() % 22000));
        nap_stage = 0;
        last_face_seq = faces_.external_seq();
    };
#endif

    while (true) {
        if (xQueueReceive(queue_, &request, pdMS_TO_TICKS(100)) == pdTRUE) {
            Execute(request);
#ifdef ESP_PLATFORM
            reset_idle_activity();
#endif
            continue;
        }
        if (power_locked_.load()) continue;
        if (roam_.load()) {
            RunRoamStep(&last_roam, &last_art);
#ifdef ESP_PLATFORM
            reset_idle_activity();
#endif
            continue;
        }

#ifdef ESP_PLATFORM
        // Idle screen director (colour TFT only): keeps the face alive with
        // micro-moods, star chasing, occasional pixel art, and gradual drowsy/nap
        // even when roam mode is off and servos stay still.
        if (!FaceController::SupportsColor() || !faces_.ready()) continue;
        const uint32_t seq = faces_.external_seq();
        if (seq != last_face_seq) {
            reset_idle_activity();
            continue;
        }
        const TickType_t now = xTaskGetTickCount();
        const uint32_t idle_ms = static_cast<uint32_t>(
            (now - last_active) * portTICK_PERIOD_MS);

        // 3) Gradual drowsy (5 min) -> nap with Zzz (7 min).
        if (idle_ms >= 7U * 60U * 1000U) {
            if (nap_stage < 2 &&
                (faces_.IsIdle() || strcmp(faces_.CurrentFaceName(), "sleepy") == 0)) {
                nap_stage = 2;
                faces_.SetIdleMood("rest");
            }
            continue;
        }
        if (idle_ms >= 5U * 60U * 1000U) {
            if (nap_stage < 1 && faces_.IsIdle()) {
                nap_stage = 1;
                faces_.SetIdleMood("sleepy");
            }
            continue;
        }

        // Only animate while the screen is naturally in `idle` so we never
        // overwrite user-picked faces, canvases, notices, or camera mirroring.
        if (!faces_.IsIdle() || static_cast<int32_t>(now - next_idle_event) < 0) {
            continue;
        }

        const uint32_t roll = NextRandom() % 100;
        const bool can_draw =
            art_store_ != nullptr && art_store_->count() > 0 &&
            (last_idle_art == 0 ||
             static_cast<uint32_t>((now - last_idle_art) * portTICK_PERIOD_MS) >= 90000U);

        struct IdleAbortCtx {
            MotionController* self;
            uint32_t seq;
        } abort_ctx{this, last_face_seq};
        auto idle_aborted = [](void* ctx) -> bool {
            const auto* c = static_cast<const IdleAbortCtx*>(ctx);
            return c->self->roam_.load() || c->self->power_locked_.load() ||
                   uxQueueMessagesWaiting(c->self->queue_) > 0 ||
                   c->self->faces_.external_seq() != c->seq;
        };

        if (can_draw && roll < 22) {
            // 2) Quietly paint a pixel artwork on the TFT without moving servos.
            if (art_store_->PlayRandom(faces_, &last_art, idle_aborted, &abort_ctx)) {
                last_idle_art = xTaskGetTickCount();
            }
        } else if (roll < 44) {
            // 4) Eyes smoothly track a glowing flying star.
            faces_.SetIdleMood("chase");
            if (DelayInterruptible(5500) && !idle_aborted(&abort_ctx)) {
                faces_.EnterIdle();
            }
        } else {
            // 1) Living daydream micro-moods.
            static constexpr const char* kIdleMoods[] = {
                "happy", "love", "surprised", "brainstorm", "thinking", "cute",
            };
            constexpr size_t kMoodCount = sizeof(kIdleMoods) / sizeof(kIdleMoods[0]);
            uint8_t idx = static_cast<uint8_t>(NextRandom() % kMoodCount);
            if (idx == last_idle_mood) idx = static_cast<uint8_t>((idx + 1) % kMoodCount);
            last_idle_mood = idx;
            faces_.SetIdleMood(kIdleMoods[idx]);
            const uint32_t hold_ms = 4000 + (NextRandom() % 3500);
            if (DelayInterruptible(hold_ms) && !idle_aborted(&abort_ctx)) {
                faces_.EnterIdle();
            }
        }

        if (faces_.external_seq() != last_face_seq) {
            reset_idle_activity();
        } else {
            next_idle_event =
                xTaskGetTickCount() + pdMS_TO_TICKS(20000 + (NextRandom() % 25000));
        }
#endif
    }
}

bool MotionController::ShouldAbortRoam() const {
    return !roam_.load() || power_locked_.load() || uxQueueMessagesWaiting(queue_) > 0;
}

void MotionController::RunRoamStep(MotionCommand* last_command, uint8_t* last_art) {
    static constexpr MotionCommand kStrolls[] = {
        MotionCommand::Forward, MotionCommand::Backward, MotionCommand::Left,
        MotionCommand::Right,   MotionCommand::Crab,     MotionCommand::Worm,
    };
    static constexpr MotionCommand kTricks[] = {
        MotionCommand::Wave,   MotionCommand::Dance,  MotionCommand::Cute,
        MotionCommand::Swim,   MotionCommand::Shake,  MotionCommand::Pushup,
        MotionCommand::Bow,    MotionCommand::Freaky, MotionCommand::Dead,
    };

    const uint32_t roll = NextRandom() % 100;
#ifdef ESP_PLATFORM
    // 20% chance to pause in stand pose and paint a pixel artwork on the TFT.
    if (art_store_ != nullptr && art_store_->count() > 0 && roll < 20) {
        Stand();
        if (ShouldAbortRoam()) return;
        art_store_->PlayRandom(
            faces_, last_art,
            [](void* ctx) { return static_cast<MotionController*>(ctx)->ShouldAbortRoam(); },
            this);
        if (ShouldAbortRoam()) return;
        const uint32_t pause_ms = 2000 + (NextRandom() % 3001);
        DelayInterruptible(pause_ms);
        return;
    }
#else
    (void)last_art;
#endif

    const bool stroll = roll < 55;
    const MotionCommand* pool = stroll ? kStrolls : kTricks;
    const size_t count = stroll ? (sizeof(kStrolls) / sizeof(kStrolls[0]))
                                : (sizeof(kTricks) / sizeof(kTricks[0]));
    size_t idx = NextRandom() % count;
    if (count > 1 && pool[idx] == *last_command) {
        idx = (idx + 1) % count;
    }
    const MotionCommand picked = pool[idx];
    *last_command = picked;

    MotionRequest request;
    request.command = picked;
    if (picked == MotionCommand::Forward || picked == MotionCommand::Backward ||
        picked == MotionCommand::Left || picked == MotionCommand::Right) {
        // Random short stroll (2-5 gait cycles) so it explores naturally.
        request.walk_cycles = static_cast<uint8_t>(2 + (NextRandom() % 4));
    }
    Execute(request);
    if (!roam_.load() || power_locked_.load() || uxQueueMessagesWaiting(queue_) > 0) {
        return;
    }

    if (picked == MotionCommand::Dead) {
        if (!DelayInterruptible(2000) || !roam_.load() || power_locked_.load()) return;
        MotionRequest stand;
        stand.command = MotionCommand::Stand;
        Execute(stand);
        if (!roam_.load() || power_locked_.load() || uxQueueMessagesWaiting(queue_) > 0) {
            return;
        }
    }

    // Pause 2-5 seconds between moves; any incoming command wakes immediately.
    const uint32_t pause_ms = 2000 + (NextRandom() % 3001);
    DelayInterruptible(pause_ms);
}

uint8_t MotionController::WalkCycles(const MotionRequest& request) const {
    return request.walk_cycles != 0 ? request.walk_cycles : walk_cycles_.load();
}

void MotionController::Execute(const MotionRequest& request) {
    current_command_ = request.command;
    ESP_LOGI(kLogTag, "command: %s", MotionCommandName(request.command));
    if (!request.keep_face) {
        SetCommandFace(request.command);
        if (request.face_override[0] != '\0') {
            ESP_ERROR_CHECK_WITHOUT_ABORT(
                faces_.SetFace(request.face_override, FaceAnimationMode::Loop));
        }
    }
    switch (request.command) {
        case MotionCommand::Stop:
            Stand();
            break;
        case MotionCommand::Rest:
            Rest();
            break;
        case MotionCommand::Stand:
            Stand();
            break;
        case MotionCommand::Forward:
            WalkForward(WalkCycles(request));
            break;
        case MotionCommand::Backward:
            WalkBackward(WalkCycles(request));
            break;
        case MotionCommand::Left:
            TurnLeft(WalkCycles(request));
            break;
        case MotionCommand::Right:
            TurnRight(WalkCycles(request));
            break;
        case MotionCommand::Wave: Wave(); break;
        case MotionCommand::Dance: Dance(); break;
        case MotionCommand::Swim: Swim(); break;
        case MotionCommand::Point: Point(); break;
        case MotionCommand::Pushup: Pushup(); break;
        case MotionCommand::Bow: Bow(); break;
        case MotionCommand::Cute: Cute(); break;
        case MotionCommand::Freaky: Freaky(); break;
        case MotionCommand::Worm: Worm(); break;
        case MotionCommand::Shake: Shake(); break;
        case MotionCommand::Shrug: Shrug(); break;
        case MotionCommand::Dead: Dead(); break;
        case MotionCommand::Crab: Crab(); break;
        case MotionCommand::SetJoint:
            Set({{request.joint, request.angle}}, true);
            break;
        case MotionCommand::SetAll:
            Set({{Joint::R1, request.angle}, {Joint::R2, request.angle},
                 {Joint::L1, request.angle}, {Joint::L2, request.angle},
                 {Joint::R4, request.angle}, {Joint::R3, request.angle},
                 {Joint::L3, request.angle}, {Joint::L4, request.angle}},
                true);
            break;
        case MotionCommand::Disable:
            ESP_ERROR_CHECK_WITHOUT_ABORT(servos_.DisableAll());
            break;
        case MotionCommand::TestJoint:
            TestJoint(request.joint);
            break;
    }
    if (uxQueueMessagesWaiting(queue_) == 0) current_command_ = MotionCommand::Stop;
}

void MotionController::SetCommandFace(MotionCommand command) {
    switch (command) {
        case MotionCommand::Stop:
        case MotionCommand::Stand:
            ESP_ERROR_CHECK_WITHOUT_ABORT(faces_.EnterIdle());
            return;
        case MotionCommand::Rest:
            ESP_ERROR_CHECK_WITHOUT_ABORT(
                faces_.SetFace("rest", FaceAnimationMode::Boomerang));
            return;
        case MotionCommand::Forward:
        case MotionCommand::Backward:
        case MotionCommand::Left:
        case MotionCommand::Right:
            ESP_ERROR_CHECK_WITHOUT_ABORT(
                faces_.SetFace("walk", FaceAnimationMode::Once));
            return;
        case MotionCommand::Dance:
            ESP_ERROR_CHECK_WITHOUT_ABORT(
                faces_.SetFace("dance", FaceAnimationMode::Loop));
            return;
        case MotionCommand::Point:
            ESP_ERROR_CHECK_WITHOUT_ABORT(
                faces_.SetFace("point", FaceAnimationMode::Boomerang));
            return;
        case MotionCommand::Dead:
            ESP_ERROR_CHECK_WITHOUT_ABORT(
                faces_.SetFace("dead", FaceAnimationMode::Boomerang));
            return;
        case MotionCommand::Wave:
        case MotionCommand::Swim:
        case MotionCommand::Pushup:
        case MotionCommand::Bow:
        case MotionCommand::Cute:
        case MotionCommand::Freaky:
        case MotionCommand::Worm:
        case MotionCommand::Shake:
        case MotionCommand::Shrug:
        case MotionCommand::Crab:
            ESP_ERROR_CHECK_WITHOUT_ABORT(
                faces_.SetFace(MotionCommandName(command), FaceAnimationMode::Once));
            return;
        case MotionCommand::SetJoint:
        case MotionCommand::SetAll:
        case MotionCommand::Disable:
        case MotionCommand::TestJoint:
            return;
    }
}

bool MotionController::DelayInterruptible(uint32_t duration_ms) {
    const TickType_t start = xTaskGetTickCount();
    const TickType_t duration = pdMS_TO_TICKS(duration_ms);
    do {
        if (uxQueueMessagesWaiting(queue_) > 0) return false;
        vTaskDelay(pdMS_TO_TICKS(5));
    } while ((xTaskGetTickCount() - start) < duration);
    return true;
}

bool MotionController::Set(std::initializer_list<JointTarget> targets, bool ease) {
    // A failed joint must not skip the rest of the frame, or a pose like
    // rest/stand is left half done until the user sends it again.
    std::array<const JointTarget*, kJointCount> failed{};
    size_t failed_count = 0;
    auto set_angle = [&](const JointTarget& target, int angle, bool final_step) {
        const esp_err_t error = servos_.SetAngle(target.joint, ClampJointAngle(target.joint, angle));
        if (error != ESP_OK && final_step) {
            ESP_LOGE(kLogTag, "set %s failed: %s", JointName(target.joint),
                     esp_err_to_name(error));
            if (failed_count < failed.size()) failed[failed_count++] = &target;
        }
    };

    // When easing, joints with a known angle glide there together; otherwise,
    // or for a joint whose output is off (it could be anywhere), it jumps,
    // staggered to spread the inrush.
    struct Ramp {
        const JointTarget* target;
        int from;
    };
    std::array<Ramp, kJointCount> ramps{};
    size_t ramp_count = 0;
    int max_delta = 0;
    for (const JointTarget& target : targets) {
        const int clamped_target = ClampJointAngle(target.joint, target.angle);
        const int from = servos_.LastLogicalAngle(target.joint);
        if (ease && kServoMaxSpeedDps > 0 && from >= 0 && ramp_count < ramps.size()) {
            if (from == clamped_target) {
                // Nothing to move; rewrite it anyway so the frame stays complete.
                set_angle(target, clamped_target, true);
                continue;
            }
            ramps[ramp_count++] = {&target, from};
            max_delta = std::max(max_delta, std::abs(clamped_target - from));
            continue;
        }
        set_angle(target, clamped_target, true);
        if (!DelayInterruptible(servo_stagger_ms_)) return false;
    }

    if (ramp_count > 0) {
        // Smoothstep starts and ends at rest and peaks at 1.5x its average
        // speed, so this duration caps the peak at kServoMaxSpeedDps.
        const uint32_t duration_ms = 1500 * static_cast<uint32_t>(max_delta) /
                                     std::max<uint32_t>(kServoMaxSpeedDps, 1);
        const uint32_t steps = std::max<uint32_t>(1, (duration_ms + kServoStepMs - 1) / kServoStepMs);
        for (uint32_t step = 1; step <= steps; ++step) {
            const float t = static_cast<float>(step) / steps;
            const float eased = t * t * (3.0f - 2.0f * t);
            for (size_t i = 0; i < ramp_count; ++i) {
                const Ramp& ramp = ramps[i];
                const int target_angle = ClampJointAngle(ramp.target->joint, ramp.target->angle);
                const int angle = ramp.from + static_cast<int>(std::lround(
                    (target_angle - ramp.from) * eased));
                set_angle(*ramp.target, angle, step == steps);
            }
            if (!DelayInterruptible(kServoStepMs)) return false;
        }
    }

    // Retry once the other legs have stopped drawing inrush current.
    bool ok = true;
    for (size_t i = 0; i < failed_count; ++i) {
        const esp_err_t error = servos_.SetAngle(
            failed[i]->joint, ClampJointAngle(failed[i]->joint, failed[i]->angle));
        if (error != ESP_OK) {
            ESP_LOGE(kLogTag, "retry %s failed: %s", JointName(failed[i]->joint),
                     esp_err_to_name(error));
            ok = false;
        }
    }
    return ok;
}

bool MotionController::Rest() {
    return Set({{Joint::R1, kR1Min}, {Joint::R2, kR2Max}, {Joint::L1, kL1Max}, {Joint::L2, kL2Min},
                {Joint::R4, 90}, {Joint::R3, 90}, {Joint::L3, 90}, {Joint::L4, 90}},
               true);
}

bool MotionController::Stand() {
    return Set({{Joint::R1, 135}, {Joint::R2, 45}, {Joint::L1, 45}, {Joint::L2, 135},
                {Joint::R4, 0}, {Joint::R3, 180}, {Joint::L3, 0}, {Joint::L4, 180}},
               true);
}

void MotionController::TestJoint(Joint joint) {
    // Swing around the current angle (or the rest angle for a disabled
    // channel) and hold there; other joints are not touched.
    constexpr int kSwingDegrees = 20;
    constexpr uint32_t kStepMs = 250;
    const int last = servos_.LastLogicalAngle(joint);
    const int center = ClampJointAngle(joint, last >= 0 ? last : 90);
    const int high = std::min(center + kSwingDegrees, SafeMaxAngle(joint));
    const int low = std::max(center - kSwingDegrees, SafeMinAngle(joint));
    for (int cycle = 0; cycle < 2; ++cycle) {
        for (const int angle : {center, high, center, low}) {
            if (!Set({{joint, angle}}, true) || !DelayInterruptible(kStepMs)) return;
        }
    }
    Set({{joint, center}}, true);
}

void MotionController::FinishLocomotion() {
    if (uxQueueMessagesWaiting(queue_) == 0) Stand();
}

void MotionController::Wave() {
    if (!Stand() || !DelayInterruptible(200)) return;
    // Cap L3 at 145 deg (instead of 180 deg) and give L2/R1 extra clearance
    // from the widened top cover so the front-left leg waves without colliding.
    if (!Set({{Joint::R4, 80}, {Joint::L3, 145}, {Joint::L2, 104}, {Joint::R1, 106}}) ||
        !DelayInterruptible(200)) return;
    if (!Set({{Joint::L3, 145}}) || !DelayInterruptible(300)) return;
    for (int i = 0; i < 4; ++i) {
        if (!Set({{Joint::L3, 145}}) || !DelayInterruptible(300)) return;
        if (!Set({{Joint::L3, 100}}) || !DelayInterruptible(300)) return;
    }
    Stand();
}

void MotionController::Dance() {
    if (!Set({{Joint::R1, kR1Min}, {Joint::R2, kR2Max}, {Joint::L1, kL1Max}, {Joint::L2, kL2Min},
              {Joint::R4, 160}, {Joint::R3, 160}, {Joint::L3, 10}, {Joint::L4, 10}}) ||
        !DelayInterruptible(300)) return;
    for (int i = 0; i < 5; ++i) {
        if (!Set({{Joint::R4, 115}, {Joint::R3, 115}, {Joint::L3, 10}, {Joint::L4, 10}}) ||
            !DelayInterruptible(300)) return;
        if (!Set({{Joint::R4, 160}, {Joint::R3, 160}, {Joint::L3, 65}, {Joint::L4, 65}}) ||
            !DelayInterruptible(300)) return;
    }
    Stand();
}

void MotionController::Swim() {
    if (!Rest()) return;
    for (int i = 0; i < 4; ++i) {
        if (!Set({{Joint::R1, 135}, {Joint::R2, 45}, {Joint::L1, 45}, {Joint::L2, 135}}) ||
            !DelayInterruptible(400)) return;
        if (!Set({{Joint::R1, kR1Min}, {Joint::R2, kR2Max}, {Joint::L1, kL1Max}, {Joint::L2, kL2Min}}) ||
            !DelayInterruptible(400)) return;
    }
    Stand();
}

void MotionController::Point() {
    if (!Set({{Joint::L2, kL2Min}, {Joint::R1, 135}, {Joint::R2, kR2Max}, {Joint::L4, 180},
              {Joint::L1, kL1Min}, {Joint::L3, 145}, {Joint::R4, 80}, {Joint::R3, 170}}) ||
        !DelayInterruptible(2000)) return;
    Stand();
}

void MotionController::Pushup() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::L1, kL1Min}, {Joint::R1, kR1Max}, {Joint::L3, 90}, {Joint::R3, 90}}) ||
        !DelayInterruptible(500)) return;
    for (int i = 0; i < 4; ++i) {
        if (!Set({{Joint::L3, 0}, {Joint::R3, 180}}) || !DelayInterruptible(600)) return;
        if (!Set({{Joint::L3, 90}, {Joint::R3, 90}}) || !DelayInterruptible(500)) return;
    }
    Stand();
}

void MotionController::Bow() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::L1, kL1Min}, {Joint::R1, kR1Max}, {Joint::L3, 0}, {Joint::R3, 180},
              {Joint::L2, kL2Max}, {Joint::R2, kR2Min}, {Joint::R4, 0}, {Joint::L4, 180}}) ||
        !DelayInterruptible(600)) return;
    if (!Set({{Joint::L3, 90}, {Joint::R3, 90}}) || !DelayInterruptible(3000)) return;
    Stand();
}

void MotionController::Cute() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::L2, kL2Max}, {Joint::R2, kR2Min}, {Joint::R4, 180}, {Joint::L4, 0},
              {Joint::L1, kL1Min}, {Joint::R1, kR1Max}, {Joint::L3, 180}, {Joint::R3, 0}}) ||
        !DelayInterruptible(200)) return;
    for (int i = 0; i < 5; ++i) {
        if (!Set({{Joint::R4, 180}, {Joint::L4, 45}}) || !DelayInterruptible(300)) return;
        if (!Set({{Joint::R4, 135}, {Joint::L4, 0}}) || !DelayInterruptible(300)) return;
    }
    Stand();
}

void MotionController::Freaky() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::L1, kL1Min}, {Joint::R1, kR1Max}, {Joint::L2, kL2Max}, {Joint::R2, kR2Min},
              {Joint::R4, 90}, {Joint::R3, 0}}) || !DelayInterruptible(200)) return;
    for (int i = 0; i < 3; ++i) {
        if (!Set({{Joint::R3, 25}}) || !DelayInterruptible(400)) return;
        if (!Set({{Joint::R3, 0}}) || !DelayInterruptible(400)) return;
    }
    Stand();
}

void MotionController::Worm() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::R1, kR1Max}, {Joint::R2, kR2Min}, {Joint::L1, kL1Min}, {Joint::L2, kL2Max},
              {Joint::R4, 90}, {Joint::R3, 90}, {Joint::L3, 90}, {Joint::L4, 90}}) ||
        !DelayInterruptible(200)) return;
    for (int i = 0; i < 5; ++i) {
        if (!Set({{Joint::R3, 45}, {Joint::L3, 135}, {Joint::R4, 45}, {Joint::L4, 135}}) ||
            !DelayInterruptible(300)) return;
        if (!Set({{Joint::R3, 135}, {Joint::L3, 45}, {Joint::R4, 135}, {Joint::L4, 45}}) ||
            !DelayInterruptible(300)) return;
    }
    Stand();
}

void MotionController::Shake() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::R1, 135}, {Joint::L1, 45}, {Joint::L3, 90}, {Joint::R3, 90},
              {Joint::L2, kL2Min}, {Joint::R2, kR2Max}}) || !DelayInterruptible(200)) return;
    for (int i = 0; i < 5; ++i) {
        if (!Set({{Joint::R4, 45}, {Joint::L4, 135}}) || !DelayInterruptible(300)) return;
        if (!Set({{Joint::R4, 0}, {Joint::L4, 180}}) || !DelayInterruptible(300)) return;
    }
    Stand();
}

void MotionController::Shrug() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::R3, 90}, {Joint::R4, 90}, {Joint::L3, 90}, {Joint::L4, 90}}) ||
        !DelayInterruptible(1000)) return;
    if (!Set({{Joint::R3, 0}, {Joint::R4, 180}, {Joint::L3, 180}, {Joint::L4, 0}}) ||
        !DelayInterruptible(1500)) return;
    Stand();
}

void MotionController::Dead() {
    if (!Stand() || !DelayInterruptible(200)) return;
    Set({{Joint::R3, 90}, {Joint::R4, 90}, {Joint::L3, 90}, {Joint::L4, 90}});
}

void MotionController::Crab() {
    if (!Stand() || !DelayInterruptible(200)) return;
    if (!Set({{Joint::R1, kR1Min}, {Joint::R2, kR2Max}, {Joint::L1, kL1Max}, {Joint::L2, kL2Min},
              {Joint::R4, 0}, {Joint::R3, 180}, {Joint::L3, 45}, {Joint::L4, 135}})) return;
    for (int i = 0; i < 5; ++i) {
        if (!Set({{Joint::R4, 45}, {Joint::R3, 135}, {Joint::L3, 0}, {Joint::L4, 180}}) ||
            !DelayInterruptible(300)) return;
        if (!Set({{Joint::R4, 0}, {Joint::R3, 180}, {Joint::L3, 45}, {Joint::L4, 135}}) ||
            !DelayInterruptible(300)) return;
    }
    Stand();
}

void MotionController::WalkForward(uint8_t cycles) { CreepWalk(cycles, true); }

void MotionController::WalkBackward(uint8_t cycles) { CreepWalk(cycles, false); }

void MotionController::CreepWalk(uint8_t cycles, bool forward) {
    // One leg steps at a time so three feet always carry the body, and all four
    // feet stay planted while pushing the body forward or backward. This avoids
    // the tipping and slipping of a two-foot diagonal trot on smooth floors.
    // Centers sit slightly toward the sides so front and rear legs share the
    // same 36-degree stride with extra clearance inside the shell's safe hip
    // limits (avoiding end-stop stalls from horn/trim tolerances).
    struct Leg {
        Joint hip;
        int hip_center;
        int forward_sign;
        Joint foot;
        int foot_down;
        int foot_up;
    };
    constexpr int kWalkStep = 36;
    constexpr int kQuarterStep = kWalkStep / 4;
    // Quadruped crawl order: rear then front on each side.
    constexpr std::array<Leg, 4> kForwardOrder = {{
        {Joint::R2, 59, +1, Joint::R4, 0, 45},     // Rear right.
        {Joint::R1, 124, +1, Joint::R3, 180, 135}, // Front right.
        {Joint::L2, 121, -1, Joint::L4, 180, 135}, // Rear left.
        {Joint::L1, 56, -1, Joint::L3, 0, 45},     // Front left.
    }};
    std::array<Leg, 4> legs = kForwardOrder;
    if (!forward) std::reverse(legs.begin(), legs.end());
    const int direction = forward ? 1 : -1;

    // Offset along the travel direction: the next leg to step starts furthest
    // behind and the one that just stepped sits furthest ahead.
    std::array<int, 4> offset{};
    for (size_t i = 0; i < legs.size(); ++i) {
        offset[i] = (static_cast<int>(i) - 2) * kQuarterStep;
    }
    auto hip = [&](size_t i) {
        return JointTarget{
            legs[i].hip,
            legs[i].hip_center + legs[i].forward_sign * direction * offset[i],
        };
    };
    auto drift = [&]() {
        // Stagger grounded hips like CreepTurn to spread servo inrush current
        // on battery power instead of firing all four hips simultaneously.
        return Set({hip(0), hip(1), hip(2), hip(3)}) &&
               DelayInterruptible(frame_delay_ms_);
    };

    // Settle into the staggered stance with every foot down (staggered to avoid
    // four-servo inrush spikes when entering the gait from Stand).
    if (!Set({hip(0), hip(1), hip(2), hip(3)}) ||
        !DelayInterruptible(frame_delay_ms_)) return;

    for (uint8_t i = 0; cycles == MotionRequest::kWalkUntilStopped || i < cycles; ++i) {
        for (size_t step = 0; step < legs.size(); ++step) {
            const Leg& leg = legs[step];
            if (!Set({{leg.foot, leg.foot_up}}) || !DelayInterruptible(frame_delay_ms_)) return;
            offset[step] = kWalkStep / 2;
            if (!Set({hip(step)}) || !DelayInterruptible(frame_delay_ms_)) return;
            if (!Set({{leg.foot, leg.foot_down}}) || !DelayInterruptible(frame_delay_ms_)) return;
            for (int& value : offset) value -= kQuarterStep;
            if (!drift()) return;
        }
    }
    FinishLocomotion();
}

void MotionController::TurnLeft(uint8_t cycles) { CreepTurn(cycles, true); }

void MotionController::TurnRight(uint8_t cycles) { CreepTurn(cycles, false); }

void MotionController::CreepTurn(uint8_t cycles, bool left) {
    // One leg steps at a time so three feet always carry the body. Each step
    // swings the lifted hip ahead by kTurnStep, then every hip drifts back a
    // quarter of that with all feet down, which turns the body. The legs stay
    // a quarter step apart, so the body never sits on the edge of the support
    // triangle the way a square stance does, and no hip reaches its end stop.
    // Every hip angle grows counterclockwise seen from above; the stagger
    // pattern needs the legs to step in the turning direction around the body.
    struct Leg {
        Joint hip;
        int hip_stand;
        Joint foot;
        int foot_down;
        int foot_up;
    };
    constexpr int kTurnStep = 22;
    constexpr std::array<Leg, 4> kCounterclockwise = {{
        {Joint::R2, 45, Joint::R4, 0, 45},     // Rear right.
        {Joint::R1, 135, Joint::R3, 180, 135}, // Front right.
        {Joint::L1, 45, Joint::L3, 0, 45},     // Front left.
        {Joint::L2, 135, Joint::L4, 180, 135}, // Rear left.
    }};
    std::array<Leg, 4> legs = kCounterclockwise;
    if (!left) std::reverse(legs.begin(), legs.end());
    const int direction = left ? 1 : -1;

    // Hip offset from stand, in the turning direction: the next leg to step
    // is furthest behind and the one that just stepped is furthest ahead.
    std::array<int, 4> offset{};
    for (size_t i = 0; i < legs.size(); ++i) offset[i] = (static_cast<int>(i) - 2) * kTurnStep / 4;
    auto hip = [&](size_t i) {
        return JointTarget{legs[i].hip, legs[i].hip_stand + direction * offset[i]};
    };
    auto drift = [&]() {
        return Set({hip(0), hip(1), hip(2), hip(3)}) && DelayInterruptible(frame_delay_ms_);
    };
    // Settle into the staggered stance with every foot down.
    if (!Set({hip(0), hip(1), hip(2), hip(3)}, true) || !DelayInterruptible(frame_delay_ms_)) return;

    for (uint8_t i = 0; cycles == MotionRequest::kWalkUntilStopped || i < cycles; ++i) {
        for (size_t step = 0; step < legs.size(); ++step) {
            const Leg& leg = legs[step];
            if (!Set({{leg.foot, leg.foot_up}}) || !DelayInterruptible(frame_delay_ms_)) return;
            offset[step] = kTurnStep / 2;
            if (!Set({hip(step)}) || !DelayInterruptible(frame_delay_ms_)) return;
            if (!Set({{leg.foot, leg.foot_down}}) || !DelayInterruptible(frame_delay_ms_)) return;
            for (int& value : offset) value -= kTurnStep / 4;
            if (!drift()) return;
        }
    }
    FinishLocomotion();
}

}  // namespace sesame
