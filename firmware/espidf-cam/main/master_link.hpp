#pragma once

#include <cstdint>

#include "camera_wifi.hpp"
#include "camlink_protocol.hpp"
#include "ota_updater.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_now.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
}

namespace sesame {

// Camera side of the ESP-NOW link to the robot (see camlink_protocol.hpp):
// finds the robot, reports this module's address and applies the Wi-Fi
// credentials the robot pushes, and its firmware update grants.
class MasterLink {
public:
    MasterLink(CameraWifi& wifi, OtaUpdater& ota) : wifi_(wifi), ota_(ota) {}

    // Call after CameraWifi::Start(); ESP-NOW runs on the station interface.
    esp_err_t Start();

private:
    struct Frame {
        uint8_t sender[camlink::kMacLength];
        uint8_t size;
        uint8_t data[sizeof(camlink::Credentials)];
    };

    static void OnReceive(const esp_now_recv_info_t* info, const uint8_t* data, int size);
    static void Task(void* context);
    void Run();
    void Handle(const Frame& frame);
    void HandleHelloAck(const Frame& frame);
    void HandleCommand(const Frame& frame, camlink::MessageType type);
    void SendHello();
    void SendStatus();
    void NewChallenge();
    void SetLed(bool on);

    CameraWifi& wifi_;
    OtaUpdater& ota_;
    QueueHandle_t frames_ = nullptr;
    uint8_t key_[camlink::kKeyLength] = {};
    uint8_t own_mac_[camlink::kMacLength] = {};
    // Link task only.
    uint8_t master_mac_[camlink::kMacLength] = {};
    bool have_master_ = false;
    uint8_t challenge_[camlink::kChallengeLength] = {};
    int64_t last_ack_us_ = 0;
    uint8_t channel_ = 1;
};

}  // namespace sesame
