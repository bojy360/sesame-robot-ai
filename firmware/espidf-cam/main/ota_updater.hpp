#pragma once

#include <atomic>
#include <cstdint>
#include <mutex>

#include "camera.hpp"
#include "camlink_protocol.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_http_server.h"
}

namespace sesame {

// Firmware updates over Wi-Fi: POST /ota with the raw .bin as the body and
// the X-Ota-Token header. The HTTP port is open to the whole LAN, so an
// upload is only accepted with a one-time token that the robot granted over
// the encrypted camera link (OtaGrant), itself asked by the App over the
// paired BLE provisioning service. A token expires after two minutes or on
// its first use.
class OtaUpdater {
public:
    explicit OtaUpdater(Camera& camera) : camera_(camera) {}

    // Link task: the robot granted `token`.
    void Grant(const uint8_t token[camlink::kOtaTokenLength]);
    // HTTP handler: writes the image to the other OTA slot, checks it is a
    // camera module firmware for this chip, boots it and restarts.
    esp_err_t HandleUpload(httpd_req_t* request);
    // Marks a freshly updated image as good once the module is reachable
    // again; an image that never gets here is rolled back on the next reset.
    static void ConfirmRunningImage();

private:
    bool TakeToken(const char* hex);

    Camera& camera_;

    std::mutex mutex_;
    uint8_t token_[camlink::kOtaTokenLength] = {};
    int64_t expires_us_ = 0;
    std::atomic<bool> busy_{false};
};

}  // namespace sesame
