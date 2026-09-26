// Records the servo timeline of every named motion by running the firmware's
// own MotionController::Execute() against a virtual clock, and prints JSON
// for the App's 3D motion simulation (assets/motions/motions.json).
//
// Build and run with ./export.sh. Timing uses the firmware defaults unless
// overridden: motion_timeline [frameDelayMs walkCycles staggerMs].
#include <array>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "motion_controller.hpp"

namespace {

struct ServoEvent {
    uint32_t time_ms;
    int channel;
    int angle;  // -1: output disabled
};

struct FaceEvent {
    uint32_t time_ms;
    std::string face;
};

uint32_t g_now_ms = 0;
std::array<int, sesame::kJointCount> g_angles{};
std::vector<ServoEvent> g_servo_events;
std::vector<FaceEvent> g_face_events;

}  // namespace

// --- ESP-IDF / FreeRTOS host stubs --------------------------------------------
const char* esp_err_to_name(esp_err_t) { return "host"; }
extern "C" {
QueueHandle_t xQueueCreate(UBaseType_t, UBaseType_t) { return nullptr; }
void vQueueDelete(QueueHandle_t) {}
BaseType_t xQueueOverwrite(QueueHandle_t, const void*) { return pdTRUE; }
BaseType_t xQueueReceive(QueueHandle_t, void*, TickType_t) { return 0; }
// No command ever interrupts a recorded motion.
UBaseType_t uxQueueMessagesWaiting(QueueHandle_t) { return 0; }
BaseType_t xTaskCreate(TaskFunction_t, const char*, uint32_t, void*, UBaseType_t, TaskHandle_t*) {
    return pdPASS;
}
void vTaskDelay(TickType_t ticks) { g_now_ms += ticks; }
TickType_t xTaskGetTickCount(void) { return g_now_ms; }
}

namespace sesame {

// --- Recording replacements for the hardware-facing classes -----------------
const char* JointName(Joint joint) {
    static constexpr const char* kNames[] = {"R1", "R2", "L1", "L2", "R4", "R3", "L3", "L4"};
    const size_t index = static_cast<size_t>(joint);
    return index < kJointCount ? kNames[index] : "?";
}

esp_err_t ServoController::SetAngle(Joint joint, int logical_angle) {
    // Default calibration: limits 0..180, no trim, not reversed.
    const int angle = logical_angle < 0 ? 0 : (logical_angle > 180 ? 180 : logical_angle);
    const int channel = static_cast<int>(joint);
    g_angles[channel] = angle;
    g_servo_events.push_back({g_now_ms, channel, angle});
    return ESP_OK;
}

esp_err_t ServoController::DisableAll() {
    for (size_t channel = 0; channel < kJointCount; ++channel) {
        g_angles[channel] = -1;
        g_servo_events.push_back({g_now_ms, static_cast<int>(channel), -1});
    }
    return ESP_OK;
}

int ServoController::LastLogicalAngle(Joint joint) const {
    return g_angles[static_cast<size_t>(joint)];
}

esp_err_t FaceController::SetFace(const char* name, FaceAnimationMode) {
    g_face_events.push_back({g_now_ms, name});
    return ESP_OK;
}

esp_err_t FaceController::EnterIdle() {
    g_face_events.push_back({g_now_ms, "idle"});
    return ESP_OK;
}

class MotionTimelineRecorder {
public:
    static void Execute(MotionController& motion, MotionCommand command) {
        motion.Execute(MotionRequest{command, Joint::R1, 90, {}});
    }
};

}  // namespace sesame

int main(int argc, char** argv) {
    using namespace sesame;
    ServoController servos;
    OledDisplay display;
    FaceController faces(display);
    MotionController motion(servos, faces);
    if (argc == 4) {
        motion.SetTiming(std::strtoul(argv[1], nullptr, 10),
                         static_cast<uint8_t>(std::strtoul(argv[2], nullptr, 10)),
                         std::strtoul(argv[3], nullptr, 10));
    }

    // Every named motion accepted by ParseMotionCommand, except stop/off.
    static constexpr const char* kCommands[] = {
        "stand", "rest", "forward", "backward", "left", "right", "wave", "dance", "swim",
        "point", "pushup", "bow", "cute", "freaky", "worm", "shake", "shrug", "dead", "crab",
    };
    // The firmware stand pose; motions start from standing.
    static constexpr std::array<int, kJointCount> kStand = {135, 45, 45, 135, 0, 180, 0, 180};

    std::printf("{\"version\":1,\"source\":\"firmware/espidf/main/motion_controller.cpp\",");
    std::printf("\"joints\":[\"R1\",\"R2\",\"L1\",\"L2\",\"R4\",\"R3\",\"L3\",\"L4\"],");
    std::printf("\"timing\":{\"frameDelayMs\":%u,\"walkCycles\":%u,\"staggerMs\":%u},",
                static_cast<unsigned>(motion.frame_delay_ms()),
                static_cast<unsigned>(motion.walk_cycles()),
                static_cast<unsigned>(motion.servo_stagger_ms()));
    std::printf("\"motions\":{");
    bool first_motion = true;
    for (const char* name : kCommands) {
        MotionCommand command;
        if (!ParseMotionCommand(name, &command)) {
            std::fprintf(stderr, "unknown command %s\n", name);
            return 1;
        }
        g_now_ms = 0;
        g_angles = kStand;
        g_servo_events.clear();
        g_face_events.clear();
        MotionTimelineRecorder::Execute(motion, command);

        std::printf("%s\"%s\":{\"durationMs\":%u,\"servo\":[", first_motion ? "" : ",", name,
                    static_cast<unsigned>(g_now_ms));
        for (size_t i = 0; i < g_servo_events.size(); ++i) {
            const ServoEvent& event = g_servo_events[i];
            std::printf("%s[%u,%d,%d]", i == 0 ? "" : ",", static_cast<unsigned>(event.time_ms),
                        event.channel, event.angle);
        }
        std::printf("],\"face\":[");
        for (size_t i = 0; i < g_face_events.size(); ++i) {
            std::printf("%s[%u,\"%s\"]", i == 0 ? "" : ",",
                        static_cast<unsigned>(g_face_events[i].time_ms),
                        g_face_events[i].face.c_str());
        }
        std::printf("]}");
        first_motion = false;
    }
    std::printf("}}\n");
    return 0;
}
