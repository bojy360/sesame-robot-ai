#include "camera.hpp"

extern "C" {
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_cam";
constexpr gpio_num_t kFlashGpio = GPIO_NUM_4;

#ifdef CONFIG_SESAME_CAM_FRAME_QVGA
constexpr framesize_t kFrameSize = FRAMESIZE_QVGA;
#else
constexpr framesize_t kFrameSize = FRAMESIZE_VGA;
#endif
#ifdef CONFIG_SESAME_CAM_VFLIP
constexpr int kVflip = 1;
#else
constexpr int kVflip = 0;
#endif
#ifdef CONFIG_SESAME_CAM_HMIRROR
constexpr int kHmirror = 1;
#else
constexpr int kHmirror = 0;
#endif

}  // namespace

esp_err_t Camera::Initialize() {
    if (ready_) return ESP_OK;
    if (mutex_ == nullptr) {
        mutex_ = xSemaphoreCreateMutex();
        ESP_RETURN_ON_FALSE(mutex_ != nullptr, ESP_ERR_NO_MEM, kLogTag, "create mutex");
    }
    gpio_config_t flash_config = {};
    flash_config.pin_bit_mask = 1ULL << kFlashGpio;
    flash_config.mode = GPIO_MODE_OUTPUT;
    ESP_RETURN_ON_ERROR(gpio_config(&flash_config), kLogTag, "configure flash GPIO");
    gpio_set_level(kFlashGpio, 0);

    const bool psram = heap_caps_get_total_size(MALLOC_CAP_SPIRAM) > 0;
    camera_config_t config = {};
    config.pin_pwdn = 32;
    config.pin_reset = -1;
    config.pin_xclk = 0;
    config.pin_sccb_sda = 26;
    config.pin_sccb_scl = 27;
    config.pin_d7 = 35;
    config.pin_d6 = 34;
    config.pin_d5 = 39;
    config.pin_d4 = 36;
    config.pin_d3 = 21;
    config.pin_d2 = 19;
    config.pin_d1 = 18;
    config.pin_d0 = 5;
    config.pin_vsync = 25;
    config.pin_href = 23;
    config.pin_pclk = 22;
    config.xclk_freq_hz = 20000000;
    config.ledc_timer = LEDC_TIMER_0;
    config.ledc_channel = LEDC_CHANNEL_0;
    config.pixel_format = PIXFORMAT_JPEG;
    config.frame_size = psram ? kFrameSize : FRAMESIZE_QVGA;
    config.jpeg_quality = CONFIG_SESAME_CAM_JPEG_QUALITY;
    config.fb_count = psram ? 2 : 1;
    config.fb_location = psram ? CAMERA_FB_IN_PSRAM : CAMERA_FB_IN_DRAM;
    config.grab_mode = psram ? CAMERA_GRAB_LATEST : CAMERA_GRAB_WHEN_EMPTY;
    config.sccb_i2c_port = 0;

    ESP_RETURN_ON_ERROR(esp_camera_init(&config), kLogTag, "initialize OV2640");
    sensor_t* sensor = esp_camera_sensor_get();
    if (sensor != nullptr) {
        sensor->set_vflip(sensor, kVflip);
        sensor->set_hmirror(sensor, kHmirror);
    }
    ESP_LOGI(kLogTag, "camera ready: PID 0x%02x, frame buffers in %s",
             sensor != nullptr ? sensor->id.PID : 0, psram ? "PSRAM" : "internal RAM");
    ready_ = true;
    return ESP_OK;
}

esp_err_t Camera::CaptureJpeg(FrameSink sink, void* context) {
    ESP_RETURN_ON_FALSE(ready_, ESP_ERR_INVALID_STATE, kLogTag, "camera not ready");
    xSemaphoreTake(mutex_, portMAX_DELAY);
    camera_fb_t* frame = esp_camera_fb_get();
    esp_err_t error = ESP_FAIL;
    if (frame != nullptr) {
        error = sink(*frame, context);
        esp_camera_fb_return(frame);
    } else {
        ESP_LOGW(kLogTag, "frame capture timed out");
    }
    xSemaphoreGive(mutex_);
    return error;
}

esp_err_t Camera::SetFlash(bool on) {
    if (mutex_ == nullptr) return ESP_ERR_INVALID_STATE;
    ESP_RETURN_ON_ERROR(gpio_set_level(kFlashGpio, on ? 1 : 0), kLogTag, "set flash");
    flash_on_ = on;
    return ESP_OK;
}

}  // namespace sesame
