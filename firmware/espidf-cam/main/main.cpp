#include "camera.hpp"
#include "camera_wifi.hpp"
#include "http_server.hpp"
#include "master_link.hpp"
#include "ota_updater.hpp"

extern "C" {
#include "esp_app_desc.h"
#include "esp_err.h"
#include "esp_log.h"
}

// Sesame camera module: an AI-Thinker ESP32-CAM on the robot's gimbal that
// only needs 5V and GND. It gets the robot's Wi-Fi over the ESP-NOW camera
// link and serves the camera to the App directly.
namespace {

constexpr char kLogTag[] = "sesame_cam";

sesame::Camera camera;
sesame::CameraWifi wifi;
sesame::OtaUpdater ota;
sesame::MasterLink master_link(wifi, ota);
sesame::HttpServer http_server(camera, wifi, ota);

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
    // Without the sensor the link still runs, so the robot can report that
    // the module is online and the log explains what failed.
    const esp_err_t camera_error = camera.Initialize();
    if (camera_error != ESP_OK) {
        ESP_LOGE(kLogTag, "OV2640 unavailable: %s; check the ribbon cable",
                 esp_err_to_name(camera_error));
    }
    ESP_ERROR_CHECK(wifi.Start());
    const esp_err_t link_error = master_link.Start();
    if (link_error != ESP_OK) {
        ESP_LOGE(kLogTag, "robot link unavailable: %s", esp_err_to_name(link_error));
    }
    // Reachable for the next update: keep this image if it was just installed.
    if (ESP_ERROR_CHECK_WITHOUT_ABORT(http_server.Start()) == ESP_OK) {
        sesame::OtaUpdater::ConfirmRunningImage();
    }
}
