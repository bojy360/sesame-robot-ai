#pragma once

#include <cstddef>
#include <cstdint>
#include <mutex>

extern "C" {
#include "esp_err.h"
#include "esp_event.h"
#include "esp_timer.h"
}

namespace sesame {

enum class WifiState : uint8_t {
    Unconfigured,  // no stored network
    Connecting,
    Connected,
    Disconnected,  // lost a working connection; retrying in the background
    Failed,        // a new network could not be joined; waits for new credentials
};

const char* WifiStateName(WifiState state);

struct WifiStatus {
    WifiState state = WifiState::Unconfigured;
    char ssid[33] = {};
    char ip[16] = {};
    int8_t rssi = 0;
    uint8_t reason = 0;  // last wifi_err_reason_t, 0 if none
};

struct WifiAccessPoint {
    char ssid[33];
    int8_t rssi;
    bool secure;
};

class WifiListener {
public:
    virtual ~WifiListener() = default;
    virtual void OnWifiStatus(const WifiStatus& status) = 0;
    virtual void OnWifiScanDone(const WifiAccessPoint* points, size_t count) = 0;
};

// Station-only Wi-Fi. Credentials are provisioned over BLE and stored by the
// Wi-Fi driver in NVS; the robot reconnects to them at boot.
class WifiManager {
public:
    static constexpr size_t kMaxScanResults = 16;

    esp_err_t Start();
    esp_err_t Connect(const char* ssid, const char* password);
    esp_err_t Forget();
    // Asynchronous; results are delivered to the listener.
    esp_err_t StartScan();
    WifiStatus status() const;
    void SetListener(WifiListener* listener) { listener_ = listener; }

private:
    static void OnEvent(void* context, esp_event_base_t base, int32_t id, void* data);
    static void OnRetryTimer(void* context);
    void HandleEvent(esp_event_base_t base, int32_t id, void* data);
    void Update(WifiState state, uint8_t reason);
    void DeliverScan();

    mutable std::mutex mutex_;
    WifiStatus status_;
    WifiListener* listener_ = nullptr;
    esp_timer_handle_t retry_timer_ = nullptr;
    uint8_t attempts_ = 0;
    bool ever_connected_ = false;  // with the current credentials
    bool scanning_ = false;
};

}  // namespace sesame
