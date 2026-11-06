#include "camera.hpp"
#include "camera_wifi.hpp"
#include "crash_report.hpp"
#include "diagnostics.hpp"
#include "http_server.hpp"
#include "master_link.hpp"

extern "C" {
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "esp_app_desc.h"
#include "esp_err.h"
#include "esp_log.h"
}

// Sesame camera module: an ESP32-CAM or ESP32S3-CAM on the robot's gimbal that
// only needs 5V and GND. It gets the robot's Wi-Fi over the ESP-NOW camera
// link and serves the camera to the App directly.
namespace sesame {
Diagnostics g_diagnostics;
}  // namespace sesame

namespace {

constexpr char kLogTag[] = "sesame_cam";

sesame::Camera camera;
sesame::CameraWifi wifi;
sesame::MasterLink master_link(wifi);
sesame::HttpServer http_server(camera, wifi);

// Keeps the sensor clock's harmonics off the Wi-Fi channel, also when the
// router moves to another one (Camera::CleanClockHz). Skipped while the
// camera is stopped, e.g. during a firmware update.
void ClockTask(void*) {
    while (true) {
        const uint8_t channel = wifi.status().channel;
        // A sensor that failed to start (or restart at a new clock) is
        // tried again every 5 s instead of staying off until reboot.
        static int retry_wait = 0;
        if (!camera.ready() && ++retry_wait >= 5) {
            retry_wait = 0;
            const int clock_hz = camera.clock_override() != 0 ? camera.clock_override()
                                 : channel != 0 ? sesame::Camera::CleanClockHz(channel)
                                                : camera.clock_hz();
            camera.RetryIfFailed(clock_hz);
        }
        if (channel != 0 && camera.ready()) {
            const int clock_hz = camera.clock_override() != 0
                                     ? camera.clock_override()
                                     : sesame::Camera::CleanClockHz(channel);
            if (clock_hz != camera.clock_hz()) {
                ESP_LOGI(kLogTag, "Wi-Fi channel %u: camera clock %d -> %d kHz", channel,
                         camera.clock_hz() / 1000, clock_hz / 1000);
                ESP_ERROR_CHECK_WITHOUT_ABORT(camera.SetClock(clock_hz));
            }
        }
        camera.CheckTorchTimeout();
        vTaskDelay(pdMS_TO_TICKS(1000));
    }
}

}  // namespace

extern "C" void app_main(void) {
    const esp_reset_reason_t reset = esp_reset_reason();
    if (reset == ESP_RST_BROWNOUT) {
        ESP_LOGE(kLogTag, "restarted after a brownout: give the module its own 5V supply, "
                          "not the servos'");
    } else {
        ESP_LOGI(kLogTag, "reset reason: %s", sesame::ResetReasonName(reset));
    }
    ESP_LOGI(kLogTag, "firmware %s", esp_app_get_description()->version);
    sesame::LoadCrashReport();
    // Without the sensor the link still runs, so the robot can report that
    // the module is online and the log explains what failed.
    const esp_err_t camera_error = camera.Initialize();
    if (camera_error != ESP_OK) {
        ESP_LOGE(kLogTag, "camera unavailable: %s; check the ribbon cable",
                 esp_err_to_name(camera_error));
    }
    ESP_ERROR_CHECK(wifi.Start());
    xTaskCreate(ClockTask, "camera_clock", 3072, nullptr, 3, nullptr);
    const esp_err_t link_error = master_link.Start();
    if (link_error != ESP_OK) {
        ESP_LOGE(kLogTag, "robot link unavailable: %s", esp_err_to_name(link_error));
    }
    ESP_ERROR_CHECK_WITHOUT_ABORT(http_server.Start());
}
