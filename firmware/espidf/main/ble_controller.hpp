#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

#include "art_store.hpp"
#include "camera_link.hpp"
#include "camera_screen.hpp"
#include "face_controller.hpp"
#include "gimbal_controller.hpp"
#include "motion_controller.hpp"
#include "ota_updater.hpp"
#include "power_monitor.hpp"
#include "servo_controller.hpp"
#include "wifi_manager.hpp"

extern "C" {
#include "esp_err.h"
}

namespace sesame {

// BLE GATT peripheral implementing Sesame BLE protocol v1 (docs/ble-protocol.md).
// Requests are JSON objects written to the command characteristic; each
// request is answered by a JSON notification on the event characteristic.
// Wi-Fi provisioning uses a separate service that requires an authenticated,
// encrypted link (LE Secure Connections, passkey shown on the OLED).
class BleController : public WifiListener {
public:
    static constexpr uint8_t kProtocolVersion = 1;

    BleController(MotionController& motion, FaceController& faces, ServoController& servos,
                  GimbalController& gimbal, WifiManager& wifi, PowerMonitor& power,
                  CameraScreen& camera_screen, CameraLink* camera_link = nullptr,
                  ArtStore* art_store = nullptr, OtaUpdater* ota = nullptr)
        : motion_(motion), faces_(faces), servos_(servos), gimbal_(gimbal), wifi_(wifi),
          power_(power), camera_screen_(camera_screen), camera_link_(camera_link),
          art_store_(art_store), ota_(ota) {}

    esp_err_t Start();

    // Protocol handlers; called from the NimBLE host task.
    void HandleRequest(const char* request, char* response, size_t response_size);
    void BuildStatus(char* output, size_t output_size) const;
    void BuildInfo(char* output, size_t output_size) const;
    void StopMotion();
    // Notifies the joint angles if they changed since the last notification
    // (or unconditionally when `force`). Called from the joint timer task.
    void PublishJoints(bool force);
    // Notifies the `battery` event when the charge state, level or percentage
    // changed, every kBatteryRefreshUs otherwise, or unconditionally when
    // `force`. Called from the joint timer task.
    void PublishBattery(bool force);
    // Notice screen: `notice` writes bitmap chunks, `notice.show` displays them.
    void HandleCanvas(const char* op, const char* request, bool has_id, uint32_t id,
                      char* response, size_t response_size);
    void HandleNotice(const char* op, const char* request, bool has_id, uint32_t id,
                      char* response, size_t response_size);
    void HandleArt(const char* op, const char* request, bool has_id, uint32_t id,
                   char* response, size_t response_size);
    void HandleOta(const char* op, const char* request, bool has_id, uint32_t id,
                   char* response, size_t response_size);
    void HandleOtaData(const uint8_t* data, size_t length);

    // Camera gimbal: absolute `pan`/`tilt`, relative `dpan`/`dtilt` and
    // speeds `vpan`/`vtilt`.
    void HandleGimbal(const char* request, bool has_id, uint32_t id, char* response,
                      size_t response_size);

    // Wi-Fi provisioning service.
    void HandleWifiRequest(const char* request, char* response, size_t response_size);
    void BuildWifiStatusEvent(char* output, size_t output_size) const;
    void OnWifiStatus(const WifiStatus& status) override;
    void OnWifiScanDone(const WifiAccessPoint* points, size_t count) override;

    // Pairing: the passkey is shown on the OLED until pairing ends.
    void OnPasskey(uint32_t passkey);
    void OnPairingFinished();

private:
    MotionController& motion_;
    FaceController& faces_;
    ServoController& servos_;
    GimbalController& gimbal_;
    WifiManager& wifi_;
    PowerMonitor& power_;
    CameraScreen& camera_screen_;
    // ESP32-CAM camera module; null when the OV2640 is wired to this board.
    CameraLink* camera_link_;
    ArtStore* art_store_;
    OtaUpdater* ota_;
    std::array<int, kJointCount> published_angles_{};
    static constexpr int64_t kBatteryRefreshUs = 10 * 1000 * 1000;
    PowerStatus published_power_{};
    int64_t battery_published_us_ = 0;
    std::atomic<bool> showing_passkey_{false};
    // Notice bitmap assembled from `notice` chunks; host task only.
    std::array<uint8_t, OledDisplay::kBufferSize> notice_{};
};

}  // namespace sesame
