#include "camera.hpp"

#include <algorithm>
#include <cstdlib>

extern "C" {
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "img_converters.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_cam";
#if CONFIG_IDF_TARGET_ESP32S3
// emakefun ESP32S3-CAM: both white LEDs share one transistor driver.
constexpr gpio_num_t kFlashGpio = GPIO_NUM_3;
#else
// AI-Thinker ESP32-CAM.
constexpr gpio_num_t kFlashGpio = GPIO_NUM_4;
#endif

#if defined(CONFIG_SESAME_CAM_FRAME_QVGA)
constexpr framesize_t kFrameSize = FRAMESIZE_QVGA;
#elif defined(CONFIG_SESAME_CAM_FRAME_VGA)
constexpr framesize_t kFrameSize = FRAMESIZE_VGA;
#else
constexpr framesize_t kFrameSize = FRAMESIZE_CIF;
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

// The software encoder's quality for a sensor-style one: the encoder runs
// 1-100 with higher better, the OV2640 4-63 with lower better. The default
// 12 becomes 80.
int EncoderQuality(int sensor_quality) {
    return std::clamp(100 - sensor_quality * 5 / 3, 10, 95);
}

}  // namespace

// The sensor clock and the DVP bus it drives radiate harmonics at whole
// multiples of XCLK. With the PCB antenna millimetres away, a harmonic
// inside the Wi-Fi channel deafens the module's own receiver: it misses the
// router's frames and ACKs, retries every large packet and the stream drops
// to a few fps although the signal is strong. Measured on channel 1: 20 MHz
// (harmonic 2420 MHz, 8 MHz from the centre) gave 3-4 fps and lost 2.5% of
// 1400-byte pings at 130 ms; 10 MHz (2410/2420 MHz) was worse; 80/3 MHz
// (2400.0 and 2426.7 MHz, both outside 2401-2423 MHz) gave 40-45 fps, 0%
// loss at 29 ms. A clock the LEDC cannot divide exactly from 80 MHz
// (24 MHz) jitters and breaks the sensor, so only 80/n is used.
int Camera::CleanClockHz(uint8_t channel) {
    if (channel < 1 || channel > 14) return kDefaultClockHz;
    const int centre_khz = channel == 14 ? 2484000 : 2407000 + 5000 * channel;
    int best_hz = kDefaultClockHz;
    int best_gap_khz = -1;
    for (int divider = 3; divider <= 5; ++divider) {  // 26.67, 20, 16 MHz
        const int clock_khz = 80000 / divider;
        const int remainder = centre_khz % clock_khz;
        const int gap_khz = std::min(remainder, clock_khz - remainder);
        // Ties keep the faster clock (more frames from the sensor).
        if (gap_khz > best_gap_khz) {
            best_gap_khz = gap_khz;
            best_hz = 80000000 / divider;
        }
    }
    return best_hz;
}

Camera::Camera() : frame_size_(kFrameSize) {}

esp_err_t Camera::Configure(framesize_t frame_size, int quality) {
    Stop();
    frame_size_ = frame_size;
    quality_ = quality;
    return Initialize(xclk_hz_);
}

esp_err_t Camera::SetClock(int xclk_hz) {
    if (xclk_hz == xclk_hz_ && ready_) return ESP_OK;
    Stop();
    return Initialize(xclk_hz);
}

esp_err_t Camera::Initialize(int xclk_hz) {
    if (ready_) return ESP_OK;
    xclk_hz_ = xclk_hz;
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
#if CONFIG_IDF_TARGET_ESP32S3
    config.pin_pwdn = -1;
    config.pin_reset = -1;
    config.pin_xclk = 15;
    config.pin_sccb_sda = 4;
    config.pin_sccb_scl = 5;
    config.pin_d7 = 16;
    config.pin_d6 = 17;
    config.pin_d5 = 18;
    config.pin_d4 = 12;
    config.pin_d3 = 10;
    config.pin_d2 = 8;
    config.pin_d1 = 9;
    config.pin_d0 = 11;
    config.pin_vsync = 6;
    config.pin_href = 7;
    config.pin_pclk = 13;
#else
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
#endif
    config.xclk_freq_hz = xclk_hz_;
    config.ledc_timer = LEDC_TIMER_0;
    config.ledc_channel = LEDC_CHANNEL_0;
    config.pixel_format = PIXFORMAT_JPEG;
    config.frame_size = psram ? frame_size_ : FRAMESIZE_QVGA;
    config.jpeg_quality = quality_;
    config.fb_count = psram ? 2 : 1;
    config.fb_location = psram ? CAMERA_FB_IN_PSRAM : CAMERA_FB_IN_DRAM;
    config.grab_mode = psram ? CAMERA_GRAB_LATEST : CAMERA_GRAB_WHEN_EMPTY;
    config.sccb_i2c_port = 0;

    if (software_jpeg_) config.pixel_format = PIXFORMAT_RGB565;
    esp_err_t error = esp_camera_init(&config);
    if (error == ESP_ERR_NOT_SUPPORTED && !software_jpeg_) {
        // A GC2145 has no JPEG output, or no known sensor answered: in that
        // case this attempt fails the same way.
        ESP_LOGW(kLogTag, "sensor without JPEG output: encoding frames in software");
        config.pixel_format = PIXFORMAT_RGB565;
        error = esp_camera_init(&config);
        software_jpeg_ = error == ESP_OK;
    }
    ESP_RETURN_ON_ERROR(error, kLogTag, "initialize camera");
    sensor_t* sensor = esp_camera_sensor_get();
    if (sensor != nullptr) {
        sensor->set_vflip(sensor, kVflip);
        sensor->set_hmirror(sensor, kHmirror);
    }
    ESP_LOGI(kLogTag, "camera ready: PID 0x%02x, XCLK %d kHz, frame buffers in %s",
             sensor != nullptr ? sensor->id.PID : 0, xclk_hz_ / 1000,
             psram ? "PSRAM" : "internal RAM");
    ready_ = true;
    return ESP_OK;
}

void Camera::Stop() {
    if (mutex_ == nullptr) return;
    xSemaphoreTake(mutex_, portMAX_DELAY);
    if (ready_) {
        ready_ = false;
        esp_camera_deinit();
        ESP_LOGI(kLogTag, "camera stopped");
    }
    xSemaphoreGive(mutex_);
}

esp_err_t Camera::CaptureJpeg(FrameSink sink, void* context) {
    ESP_RETURN_ON_FALSE(ready_, ESP_ERR_INVALID_STATE, kLogTag, "camera not ready");
    xSemaphoreTake(mutex_, portMAX_DELAY);
    // Stop() may have run while this waited.
    if (!ready_) {
        xSemaphoreGive(mutex_);
        return ESP_ERR_INVALID_STATE;
    }
    camera_fb_t* frame = esp_camera_fb_get();
    esp_err_t error = ESP_FAIL;
    if (frame == nullptr) {
        ESP_LOGW(kLogTag, "frame capture timed out");
    } else if (frame->format == PIXFORMAT_JPEG) {
        error = sink(*frame, context);
        esp_camera_fb_return(frame);
    } else {
        camera_fb_t encoded = *frame;
        encoded.format = PIXFORMAT_JPEG;
        const bool ok = frame2jpg(frame, EncoderQuality(quality_), &encoded.buf, &encoded.len);
        // Free the sensor's buffer before the slow part, sending.
        esp_camera_fb_return(frame);
        if (ok) {
            error = sink(encoded, context);
            free(encoded.buf);
        } else {
            ESP_LOGW(kLogTag, "JPEG encoding failed");
        }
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
