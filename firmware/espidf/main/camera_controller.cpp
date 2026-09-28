#include "camera_controller.hpp"

extern "C" {
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_camera";

// Frame buffers live in PSRAM when it is enabled (N16R8 octal PSRAM);
// without it only a small single-buffered frame fits in internal RAM.
bool HasPsram() { return heap_caps_get_total_size(MALLOC_CAP_SPIRAM) > 0; }

#ifdef CONFIG_SESAME_CAMERA_VFLIP
constexpr int kVflip = 1;
#else
constexpr int kVflip = 0;
#endif
#ifdef CONFIG_SESAME_CAMERA_HMIRROR
constexpr int kHmirror = 1;
#else
constexpr int kHmirror = 0;
#endif

}  // namespace

esp_err_t CameraController::Initialize() {
    if (ready_) return ESP_OK;
    if (mutex_ == nullptr) {
        mutex_ = xSemaphoreCreateMutex();
        ESP_RETURN_ON_FALSE(mutex_ != nullptr, ESP_ERR_NO_MEM, kLogTag, "create mutex");
    }
    if (pins_.flash >= 0) {
        gpio_config_t flash_config = {};
        flash_config.pin_bit_mask = 1ULL << pins_.flash;
        flash_config.mode = GPIO_MODE_OUTPUT;
        ESP_RETURN_ON_ERROR(gpio_config(&flash_config), kLogTag, "configure flash GPIO");
        gpio_set_level(static_cast<gpio_num_t>(pins_.flash), 0);
    }

    const bool psram = HasPsram();
    camera_config_t config = {};
    config.pin_pwdn = pins_.pwdn;
    config.pin_reset = pins_.reset;
    config.pin_xclk = pins_.xclk;
    config.pin_sccb_sda = pins_.sda;
    config.pin_sccb_scl = pins_.scl;
    config.pin_d7 = pins_.d7;
    config.pin_d6 = pins_.d6;
    config.pin_d5 = pins_.d5;
    config.pin_d4 = pins_.d4;
    config.pin_d3 = pins_.d3;
    config.pin_d2 = pins_.d2;
    config.pin_d1 = pins_.d1;
    config.pin_d0 = pins_.d0;
    config.pin_vsync = pins_.vsync;
    config.pin_href = pins_.href;
    config.pin_pclk = pins_.pclk;
    config.xclk_freq_hz = 20000000;
    config.ledc_timer = LEDC_TIMER_0;
    config.ledc_channel = LEDC_CHANNEL_0;
    config.pixel_format = PIXFORMAT_JPEG;
    config.frame_size = psram ? FRAMESIZE_VGA : FRAMESIZE_QVGA;
    config.jpeg_quality = 12;
    config.fb_count = psram ? 2 : 1;
    config.fb_location = psram ? CAMERA_FB_IN_PSRAM : CAMERA_FB_IN_DRAM;
    config.grab_mode = psram ? CAMERA_GRAB_LATEST : CAMERA_GRAB_WHEN_EMPTY;
    // PCA9685 owns I2C0; SCCB gets its own controller on separate pins.
    config.sccb_i2c_port = 1;

    ESP_RETURN_ON_ERROR(esp_camera_init(&config), kLogTag, "initialize OV2640");
    sensor_t* sensor = esp_camera_sensor_get();
    if (sensor != nullptr) {
        // Vertical flip plus horizontal mirror = 180 degree rotation.
        sensor->set_vflip(sensor, kVflip);
        sensor->set_hmirror(sensor, kHmirror);
    }
    ESP_LOGI(kLogTag, "camera ready: PID 0x%02x, %s, frame buffers in %s",
             sensor != nullptr ? sensor->id.PID : 0, psram ? "640x480" : "320x240",
             psram ? "PSRAM" : "internal RAM");
    ready_ = true;
    return ESP_OK;
}

esp_err_t CameraController::CaptureJpeg(FrameSink sink, void* context) {
    ESP_RETURN_ON_FALSE(ready_, ESP_ERR_INVALID_STATE, kLogTag, "camera not ready");
    xSemaphoreTake(mutex_, portMAX_DELAY);
    camera_fb_t* frame = esp_camera_fb_get();
    esp_err_t error = ESP_FAIL;
    if (frame != nullptr) {
        error = sink(*frame, context);
        esp_camera_fb_return(frame);
    } else {
        ESP_LOGW(kLogTag, "frame capture timed out; check PCLK/VSYNC/HREF wiring");
    }
    xSemaphoreGive(mutex_);
    return error;
}

esp_err_t CameraController::SetFlash(bool on) {
    ESP_RETURN_ON_FALSE(pins_.flash >= 0, ESP_ERR_NOT_SUPPORTED, kLogTag, "no flash GPIO");
    if (mutex_ == nullptr) return ESP_ERR_INVALID_STATE;
    ESP_RETURN_ON_ERROR(gpio_set_level(static_cast<gpio_num_t>(pins_.flash), on ? 1 : 0),
                        kLogTag, "set flash");
    flash_on_ = on;
    return ESP_OK;
}

}  // namespace sesame
