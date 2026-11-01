#pragma once

#include <cstdint>
#include <mutex>

#include "camlink_protocol.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_event.h"
#include "esp_timer.h"
}

namespace sesame {

struct CameraWifiStatus {
    camlink::CameraWifiState state = camlink::CameraWifiState::Unconfigured;
    char ssid[33] = {};
    char ip[16] = {};
    int8_t rssi = 0;
    uint8_t channel = 0;  // while connected
};

// Station-only Wi-Fi. The robot pushes credentials over the camera link; the
// Wi-Fi driver stores them in NVS so the module rejoins on its own at boot.
class CameraWifi {
public:
    esp_err_t Start();
    esp_err_t Connect(const char* ssid, const char* password);
    esp_err_t Forget();
    // Leaves the stored network (kept in NVS) so the camera link can hop
    // channels to find a robot that moved to another network. Reports
    // Failed, which makes the robot push its network. Only at boot.
    esp_err_t Suspend();
    // Rejoins the stored network after Suspend() found no robot.
    esp_err_t Resume();
    CameraWifiStatus status() const;

private:
    static void OnEvent(void* context, esp_event_base_t base, int32_t id, void* data);
    static void OnRetryTimer(void* context);
    void Retry();
    void HandleEvent(esp_event_base_t base, int32_t id, void* data);

    mutable std::mutex mutex_;
    CameraWifiStatus status_;
    esp_timer_handle_t retry_timer_ = nullptr;
    uint8_t attempts_ = 0;
    bool ever_connected_ = false;  // with the current credentials
    bool suspended_ = false;
};

}  // namespace sesame
