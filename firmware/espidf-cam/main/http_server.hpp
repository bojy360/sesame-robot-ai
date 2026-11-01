#pragma once

#include <mutex>

#include "camera.hpp"
#include "camera_wifi.hpp"
#include "ota_updater.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_http_server.h"
#include "esp_system.h"
}

namespace sesame {

// Short name of the last reset cause ("brownout", "poweron", ...).
const char* ResetReasonName(esp_reset_reason_t reason);

// Same endpoints as the robot firmware's local camera, so clients only swap
// the host: GET /capture[?flash=1] on port 80, MJPEG on :81/stream. Also
// GET /status and the token-gated POST /ota (see OtaUpdater).
class HttpServer {
public:
    HttpServer(Camera& camera, CameraWifi& wifi, OtaUpdater& ota)
        : camera_(camera), wifi_(wifi), ota_(ota) {}
    esp_err_t Start();

private:
    static HttpServer* Self(httpd_req_t* request);
    static esp_err_t CaptureHandler(httpd_req_t* request);
    static esp_err_t StatusHandler(httpd_req_t* request);
    static esp_err_t StreamHandler(httpd_req_t* request);
    static esp_err_t OtaHandler(httpd_req_t* request);
    static esp_err_t DebugPageHandler(httpd_req_t* request);
    static esp_err_t ControlHandler(httpd_req_t* request);

    // The last 5 s of the running stream, for /status; zeros without one.
    struct StreamStats {
        float fps = 0;
        unsigned kb_per_frame = 0;
        unsigned capture_ms = 0;
        unsigned send_ms = 0;
    };
    void SetStreamStats(const StreamStats& stats);

    Camera& camera_;
    CameraWifi& wifi_;
    std::mutex stats_mutex_;
    StreamStats stream_stats_;
    OtaUpdater& ota_;
    httpd_handle_t server_ = nullptr;
    // MJPEG runs on its own server so a long-lived stream never blocks
    // /capture on port 80.
    httpd_handle_t stream_server_ = nullptr;
};

}  // namespace sesame
