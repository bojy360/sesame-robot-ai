#include "camera.hpp"

#include <algorithm>
#include <cstdlib>

extern "C" {
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_rom_sys.h"
#include "esp_timer.h"
#include "img_converters.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_cam";
#if CONFIG_IDF_TARGET_ESP32S3
// ESP32-S3-CAM V1.1: GPIO 1 -> 1 kOhm -> SS8550 (PNP, emitter on 3V3), whose
// collector drives the LED without a series resistor: on when low.
// emakefun: GPIO 3, both white LEDs on one NPN transistor: on when high.
constexpr int kFlashGpio = CONFIG_SESAME_CAM_FLASH_GPIO;
#ifdef CONFIG_SESAME_CAM_FLASH_ACTIVE_LOW
constexpr int kFlashOnLevel = 0;
#else
constexpr int kFlashOnLevel = 1;
#endif
#else
// AI-Thinker ESP32-CAM.
constexpr int kFlashGpio = 4;
constexpr int kFlashOnLevel = 1;
#endif
// The V1.1 LED has no series resistor: a torch or strobe left on is switched off.
constexpr int64_t kTorchTimeoutUs = 30 * 1000 * 1000;
constexpr int64_t kStrobeOnUs = 50 * 1000;
constexpr int64_t kStrobeOffUs = 150 * 1000;
constexpr int kInitAttempts = 3;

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
//
// ESP32-S3 boards keep 80/3 MHz unless a harmonic falls within 4 MHz of the
// channel centre (channels 4, 9 and 10): at 640x480 it gives 31 fps where
// 20 MHz stops at 25. Measured on the ESP32-S3-CAM V1.1 on channel 5 at
// -25 dBm (harmonic 5.3 MHz from the centre): 31.5 fps at 640x480 with no
// stall over 200 ms, against 25.0 fps at 20 MHz. The AI-Thinker ESP32-CAM
// keeps the farthest harmonic, as measured above.
int Camera::CleanClockHz(uint8_t channel) {
    if (channel < 1 || channel > 14) return kDefaultClockHz;
    const int centre_khz = channel == 14 ? 2484000 : 2407000 + 5000 * channel;
    const auto gap_khz_for = [centre_khz](int clock_khz) {
        const int remainder = centre_khz % clock_khz;
        return std::min(remainder, clock_khz - remainder);
    };
#if CONFIG_IDF_TARGET_ESP32S3
    constexpr int kFastClockMinGapKhz = 4000;
    if (gap_khz_for(80000 / 3) >= kFastClockMinGapKhz) return kDefaultClockHz;
#endif
    int best_hz = kDefaultClockHz;
    int best_gap_khz = -1;
    for (int divider = 3; divider <= 5; ++divider) {  // 26.67, 20, 16 MHz
        const int gap_khz = gap_khz_for(80000 / divider);
        // Ties keep the faster clock (more frames from the sensor).
        if (gap_khz > best_gap_khz) {
            best_gap_khz = gap_khz;
            best_hz = 80000000 / divider;
        }
    }
    return best_hz;
}

Camera::Camera() : frame_size_(kFrameSize) {
    tuning_.vflip = kVflip;
    tuning_.hmirror = kHmirror;
}

const char* Camera::SensorName(uint16_t pid) {
    switch (pid) {
        case 0x26: return "OV2640";
        case 0x2145: return "GC2145";
        case 0x3660: return "OV3660";
        case 0x5640: return "OV5640";
        case 0: return "none";
        default: return "unknown";
    }
}

const char* Camera::BoardName() {
#if defined(CONFIG_SESAME_CAM_BOARD_EMAKEFUN)
    return "emakefun ESP32S3-CAM";
#elif CONFIG_IDF_TARGET_ESP32S3
    return "ESP32-S3-CAM V1.1";
#else
    return "AI-Thinker ESP32-CAM";
#endif
}

void Camera::ApplyTuning() {
    sensor_t* sensor = esp_camera_sensor_get();
    if (sensor == nullptr) return;
    sensor->set_vflip(sensor, tuning_.vflip);
    sensor->set_hmirror(sensor, tuning_.hmirror);
    sensor->set_brightness(sensor, tuning_.brightness);
    sensor->set_contrast(sensor, tuning_.contrast);
    sensor->set_saturation(sensor, tuning_.saturation);
    sensor->set_ae_level(sensor, tuning_.ae_level);
    sensor->set_awb_gain(sensor, 1);
    sensor->set_wb_mode(sensor, tuning_.wb_mode);
}

esp_err_t Camera::SetTuning(const Tuning& tuning) {
    if (mutex_ == nullptr) {
        tuning_ = tuning;
        return ESP_OK;
    }
    xSemaphoreTake(mutex_, portMAX_DELAY);
    tuning_ = tuning;
    if (ready_) ApplyTuning();
    xSemaphoreGive(mutex_);
    return ESP_OK;
}

esp_err_t Camera::Configure(framesize_t frame_size, int quality) {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    StopLocked();
    frame_size_ = frame_size;
    quality_ = quality;
    return InitializeLocked(xclk_hz_);
}

esp_err_t Camera::SetClock(int xclk_hz) {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    if (xclk_hz == xclk_hz_ && ready_) return ESP_OK;
    StopLocked();
    return InitializeLocked(xclk_hz);
}

esp_err_t Camera::Initialize(int xclk_hz) {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    return InitializeLocked(xclk_hz);
}

void Camera::Stop() {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    StopLocked();
    wanted_ = false;
}

esp_err_t Camera::RetryIfFailed(int xclk_hz) {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    if (ready_ || !wanted_) return ESP_OK;
    ++retries_;
    ESP_LOGW(kLogTag, "camera retry %lu", static_cast<unsigned long>(retries_));
    return InitializeLocked(xclk_hz);
}

// The sensor has neither a reset nor a power-down pin here, so it keeps
// running through a reset of the ESP32. A reset in the middle of an SCCB
// read can leave it holding SDA low; then no address answers the probe
// ("Detected camera not supported") until the sensor loses power. Nine SCL
// pulses let it shift out the rest of its byte, and a STOP frees the bus.
void Camera::RecoverSccbBus() {
#if CONFIG_IDF_TARGET_ESP32S3
    constexpr gpio_num_t kSda = GPIO_NUM_4, kScl = GPIO_NUM_5;
#else
    constexpr gpio_num_t kSda = GPIO_NUM_26, kScl = GPIO_NUM_27;
#endif
    gpio_config_t config = {};
    config.pin_bit_mask = (1ULL << kSda) | (1ULL << kScl);
    config.mode = GPIO_MODE_INPUT_OUTPUT_OD;
    config.pull_up_en = GPIO_PULLUP_ENABLE;
    gpio_set_level(kSda, 1);
    gpio_set_level(kScl, 1);
    gpio_config(&config);
    esp_rom_delay_us(10);
    if (gpio_get_level(kSda) == 0) {
        ESP_LOGW(kLogTag, "SCCB SDA held low: clocking the sensor free");
        for (int i = 0; i < 9 && gpio_get_level(kSda) == 0; ++i) {
            gpio_set_level(kScl, 0);
            esp_rom_delay_us(10);
            gpio_set_level(kScl, 1);
            esp_rom_delay_us(10);
        }
    }
    // STOP: SDA rises while SCL is high.
    gpio_set_level(kSda, 0);
    esp_rom_delay_us(10);
    gpio_set_level(kScl, 1);
    esp_rom_delay_us(10);
    gpio_set_level(kSda, 1);
    esp_rom_delay_us(10);
    gpio_reset_pin(kSda);
    gpio_reset_pin(kScl);
}

esp_err_t Camera::InitializeLocked(int xclk_hz) {
    if (ready_) return ESP_OK;
    wanted_ = true;
    xclk_hz_ = xclk_hz;
    if (mutex_ == nullptr) {
        mutex_ = xSemaphoreCreateMutex();
        ESP_RETURN_ON_FALSE(mutex_ != nullptr, ESP_ERR_NO_MEM, kLogTag, "create mutex");
    }
    if (kFlashGpio >= 0 && !flash_configured_) {
        flash_configured_ = true;
        // Level first, so the LED does not blink while the pin turns output.
        const gpio_num_t flash_gpio = static_cast<gpio_num_t>(kFlashGpio);
        gpio_set_level(flash_gpio, flash_on_ ? kFlashOnLevel : !kFlashOnLevel);
        gpio_config_t flash_config = {};
        flash_config.pin_bit_mask = 1ULL << (kFlashGpio >= 0 ? kFlashGpio : 0);
        flash_config.mode = GPIO_MODE_OUTPUT;
        ESP_RETURN_ON_ERROR(gpio_config(&flash_config), kLogTag, "configure flash GPIO");
    }

    const bool psram = heap_caps_get_total_size(MALLOC_CAP_SPIRAM) > 0;
    camera_config_t config = {};
#if CONFIG_IDF_TARGET_ESP32S3
    // ESP32-S3-EYE wiring, shared by the ESP32-S3-CAM V1.1 and emakefun.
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

    // A probe that finds no sensor is retried a few times: right after power
    // up or a reset the sensor may not answer yet.
    esp_err_t error = ESP_FAIL;
    for (int attempt = 0; attempt < kInitAttempts; ++attempt) {
        if (attempt > 0) vTaskDelay(pdMS_TO_TICKS(200));
        RecoverSccbBus();
        config.pixel_format = software_jpeg_ ? PIXFORMAT_RGB565 : PIXFORMAT_JPEG;
        error = esp_camera_init(&config);
        if (error == ESP_ERR_NOT_SUPPORTED && !software_jpeg_) {
            // A GC2145 has no JPEG output, or no known sensor answered: in
            // that case this attempt fails the same way.
            config.pixel_format = PIXFORMAT_RGB565;
            error = esp_camera_init(&config);
            if (error == ESP_OK) {
                ESP_LOGW(kLogTag, "sensor without JPEG output: encoding frames in software");
                software_jpeg_ = true;
            }
        }
        if (error == ESP_OK) break;
        ESP_LOGW(kLogTag, "camera attempt %d/%d: %s", attempt + 1, kInitAttempts,
                 esp_err_to_name(error));
    }
    last_error_ = error;
    ESP_RETURN_ON_ERROR(error, kLogTag, "initialize camera");
    sensor_t* sensor = esp_camera_sensor_get();
    sensor_pid_ = sensor != nullptr ? sensor->id.PID : 0;
    ApplyTuning();
    ESP_LOGI(kLogTag, "camera ready on %s: PID 0x%02x (%s), XCLK %d kHz, frame buffers in %s",
             BoardName(), sensor_pid_, SensorName(sensor_pid_), xclk_hz_ / 1000,
             psram ? "PSRAM" : "internal RAM");
    ready_ = true;
    return ESP_OK;
}

void Camera::StopLocked() {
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

void Camera::StopStrobeInternal() {
    if (strobe_timer_ != nullptr) {
        esp_timer_stop(strobe_timer_);
    }
    strobe_on_.store(false);
    strobe_led_high_.store(false);
}

void Camera::StrobeTimerCallback(void* arg) {
    auto* self = static_cast<Camera*>(arg);
    if (!self->strobe_on_.load() || kFlashGpio < 0) return;
    if (esp_timer_get_time() - self->strobe_on_since_us_ > kTorchTimeoutUs) {
        ESP_LOGI(kLogTag, "flash strobe on for %lld s: switching it off",
                 kTorchTimeoutUs / 1000000);
        self->strobe_on_.store(false);
        self->strobe_led_high_.store(false);
        gpio_set_level(static_cast<gpio_num_t>(kFlashGpio), !kFlashOnLevel);
        self->flash_on_ = false;
        return;
    }
    const bool next_on = !self->strobe_led_high_.load();
    self->strobe_led_high_.store(next_on);
    gpio_set_level(static_cast<gpio_num_t>(kFlashGpio),
                   next_on ? kFlashOnLevel : !kFlashOnLevel);
    esp_timer_start_once(self->strobe_timer_, next_on ? kStrobeOnUs : kStrobeOffUs);
}

esp_err_t Camera::SetFlash(bool on) {
    if (mutex_ == nullptr || kFlashGpio < 0) return ESP_ERR_INVALID_STATE;
    if (strobe_on_.load()) StopStrobeInternal();
    ESP_RETURN_ON_ERROR(gpio_set_level(static_cast<gpio_num_t>(kFlashGpio),
                                       on ? kFlashOnLevel : !kFlashOnLevel),
                        kLogTag, "set flash");
    if (on && !flash_on_) flash_on_since_us_ = esp_timer_get_time();
    flash_on_ = on;
    return ESP_OK;
}

esp_err_t Camera::SetStrobe(bool on) {
    if (mutex_ == nullptr || kFlashGpio < 0) return ESP_ERR_INVALID_STATE;
    if (!on) {
        StopStrobeInternal();
        ESP_RETURN_ON_ERROR(gpio_set_level(static_cast<gpio_num_t>(kFlashGpio), !kFlashOnLevel),
                            kLogTag, "set flash off");
        flash_on_ = false;
        return ESP_OK;
    }
    if (strobe_timer_ == nullptr) {
        const esp_timer_create_args_t args = {
            .callback = &Camera::StrobeTimerCallback,
            .arg = this,
            .dispatch_method = ESP_TIMER_TASK,
            .name = "cam_strobe",
            .skip_unhandled_events = true,
        };
        ESP_RETURN_ON_ERROR(esp_timer_create(&args, &strobe_timer_), kLogTag,
                            "create strobe timer");
    }
    if (strobe_on_.load()) {
        return ESP_OK;
    }
    flash_on_ = false;
    strobe_on_since_us_ = esp_timer_get_time();
    strobe_on_.store(true);
    strobe_led_high_.store(true);
    ESP_RETURN_ON_ERROR(gpio_set_level(static_cast<gpio_num_t>(kFlashGpio), kFlashOnLevel),
                        kLogTag, "set strobe on");
    ESP_RETURN_ON_ERROR(esp_timer_start_once(strobe_timer_, kStrobeOnUs), kLogTag,
                        "start strobe timer");
    return ESP_OK;
}

}  // namespace sesame

namespace sesame {

int Camera::flash_gpio() { return kFlashGpio; }

void Camera::CheckTorchTimeout() {
    if (flash_on_ && !strobe_on_.load() &&
        esp_timer_get_time() - flash_on_since_us_ > kTorchTimeoutUs) {
        ESP_LOGI(kLogTag, "flash LED on for %lld s: switching it off",
                 kTorchTimeoutUs / 1000000);
        SetFlash(false);
    }
    if (strobe_on_.load() && esp_timer_get_time() - strobe_on_since_us_ > kTorchTimeoutUs) {
        ESP_LOGI(kLogTag, "flash strobe on for %lld s: switching it off",
                 kTorchTimeoutUs / 1000000);
        SetStrobe(false);
    }
}

}  // namespace sesame
