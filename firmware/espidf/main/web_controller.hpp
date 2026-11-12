#pragma once

#include <atomic>

#include "camera_controller.hpp"
#include "camera_link.hpp"
#include "face_controller.hpp"
#include "gimbal_controller.hpp"
#include "motion_controller.hpp"
#include "power_monitor.hpp"
#include "servo_controller.hpp"
#include "wifi_manager.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_http_server.h"
#include "esp_timer.h"
}

namespace sesame {

class WebController {
public:
    // `/api/drive` walking stops this long after the last refresh, so a
    // remote cockpit that crashes or loses Wi-Fi cannot leave it walking.
    static constexpr uint32_t kDriveTimeoutMs = 600;

    WebController(MotionController& motion, FaceController& faces, ServoController& servos,
                  GimbalController& gimbal, WifiManager& wifi, CameraController& camera,
                  PowerMonitor& power, CameraLink* camera_link = nullptr)
        : motion_(motion), faces_(faces), servos_(servos), gimbal_(gimbal), wifi_(wifi),
          camera_(camera), power_(power), camera_link_(camera_link) {}
    // Starts the H5/HTTP server; Wi-Fi itself is owned by WifiManager.
    esp_err_t Start();

private:
    static WebController* Self(httpd_req_t* request);
    static esp_err_t RootHandler(httpd_req_t* request);
    static esp_err_t CommandHandler(httpd_req_t* request);
    static esp_err_t GetSettingsHandler(httpd_req_t* request);
    static esp_err_t SetSettingsHandler(httpd_req_t* request);
    static esp_err_t StatusHandler(httpd_req_t* request);
    static esp_err_t ApiCommandHandler(httpd_req_t* request);
    static esp_err_t CaptureHandler(httpd_req_t* request);
    static esp_err_t StreamHandler(httpd_req_t* request);
    static esp_err_t WifiStatusHandler(httpd_req_t* request);
    static esp_err_t WifiUnsupportedHandler(httpd_req_t* request);
    static esp_err_t CaptiveFallbackHandler(httpd_req_t* request);
    static esp_err_t DriveHandler(httpd_req_t* request);
    static esp_err_t GimbalHandler(httpd_req_t* request);
    static void DriveWatchdog(void* context);
    static esp_err_t SendBatteryLow(httpd_req_t* request);

    esp_err_t StartHttpServer();
    esp_err_t StartStreamServer();
    esp_err_t SubmitNamed(const char* name, const char* face_override = nullptr);

    MotionController& motion_;
    FaceController& faces_;
    ServoController& servos_;
    GimbalController& gimbal_;
    WifiManager& wifi_;
    CameraController& camera_;
    PowerMonitor& power_;
    // ESP32-CAM camera module; null when the OV2640 is wired to this board.
    CameraLink* camera_link_;
    httpd_handle_t server_ = nullptr;
    // MJPEG runs on its own server so a long-lived stream never blocks the
    // H5 page and API on port 80.
    httpd_handle_t stream_server_ = nullptr;
    // Locomotion started by `/api/drive` (Stop when none) and when it expires.
    std::atomic<MotionCommand> drive_move_{MotionCommand::Stop};
    std::atomic<int64_t> drive_deadline_us_{0};
    esp_timer_handle_t drive_timer_ = nullptr;
};

}  // namespace sesame
