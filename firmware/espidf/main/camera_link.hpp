#pragma once

#include <cstdint>
#include <mutex>

#include "camlink_protocol.hpp"
#include "wifi_manager.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_now.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
}

namespace sesame {

struct CameraLinkStatus {
    bool online = false;  // an authenticated Status arrived recently
    camlink::CameraWifiState state = camlink::CameraWifiState::Unconfigured;
    char ssid[33] = {};
    char ip[16] = {};  // empty unless online and connected
    int8_t rssi = 0;
};

// Master side of the ESP-NOW link to an ESP32-CAM camera module
// (CONFIG_SESAME_CAMERA_REMOTE). The camera joins the robot's Wi-Fi with
// credentials pushed from here and serves /capture and :81/stream itself;
// this class only tracks its address so BLE and HTTP clients can reach it.
class CameraLink {
public:
    using Listener = void (*)(void* context);

    explicit CameraLink(WifiManager& wifi) : wifi_(wifi) {}

    // Call after WifiManager::Start(); ESP-NOW runs on the station interface.
    esp_err_t Start();
    CameraLinkStatus status() const;
    // Called from the link task when the camera goes online/offline or its
    // Wi-Fi state or address changes.
    void SetListener(Listener listener, void* context);
    // Lets the camera accept one firmware upload carrying `token` (BLE
    // `cam.ota`, paired link only). The link task sends it right away;
    // ESP_ERR_INVALID_STATE while the camera is offline.
    esp_err_t GrantOta(const uint8_t token[camlink::kOtaTokenLength]);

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
    void HandleHello(const Frame& frame);
    void HandleStatus(const Frame& frame);
    // Pushes credentials or Forget when the camera's network differs from ours.
    void Sync();
    void Notify();
    void SendOtaGrant();

    WifiManager& wifi_;
    QueueHandle_t frames_ = nullptr;
    uint8_t key_[camlink::kKeyLength] = {};
    uint8_t own_mac_[camlink::kMacLength] = {};
    // Link task only.
    uint8_t camera_mac_[camlink::kMacLength] = {};
    bool have_camera_ = false;
    uint8_t challenge_[camlink::kChallengeLength] = {};
    int64_t last_status_us_ = 0;
    int64_t last_push_us_ = 0;
    int64_t connecting_since_us_ = 0;

    mutable std::mutex mutex_;
    CameraLinkStatus status_;
    // Written by GrantOta, sent by the link task.
    bool ota_pending_ = false;
    uint8_t ota_token_[camlink::kOtaTokenLength] = {};
    Listener listener_ = nullptr;
    void* listener_context_ = nullptr;
};

}  // namespace sesame
