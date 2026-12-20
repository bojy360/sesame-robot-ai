#pragma once

#include <atomic>
#include <mutex>

#include "sdkconfig.h"

extern "C" {
#include "esp_camera.h"
#include "esp_err.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
}

namespace sesame {

// Camera on the AI-Thinker ESP32-CAM, or on an ESP32-S3 board (ESP32-S3-CAM
// V1.1 or emakefun ESP32S3-CAM, menuconfig), chosen by the build target. The
// pins are fixed by the board. An OV2640 makes JPEG itself; a GC2145 is found
// at start-up and encoded in software.
class Camera {
public:
    Camera();

    // Used on every Wi-Fi channel except 4, 9 and 10 on ESP32-S3 boards, and
    // on channels 1, 2, 6, 7, 11, 12 and 13 on the ESP32-CAM (CleanClockHz).
    static constexpr int kDefaultClockHz = 80000000 / 3;

    // The sensor clock (XCLK) for Wi-Fi `channel`: of the clocks the LEDC
    // makes exactly from the 80 MHz bus (80/3, 80/4, 80/5 MHz), the one
    // whose harmonics stay farthest from the channel's centre.
    static int CleanClockHz(uint8_t channel);

    esp_err_t Initialize(int xclk_hz = kDefaultClockHz);
    // Restarts the sensor at `xclk_hz` unless it already runs at it.
    esp_err_t SetClock(int xclk_hz);
    int clock_hz() const { return xclk_hz_; }

    // Debug page (/control), until reboot: restarts the sensor with this
    // frame size and JPEG quality (4-63, lower is better and larger).
    esp_err_t Configure(framesize_t frame_size, int quality);
    framesize_t frame_size() const { return frame_size_; }
    int quality() const { return quality_; }
    // Sensor model from the last start (0x26 = OV2640, 0x2145 = GC2145).
    uint16_t sensor_pid() const { return sensor_pid_; }
    static const char* SensorName(uint16_t pid);
    static const char* BoardName();

    // Stream frame rate cap, 0 = unlimited; read by the stream every frame.
    int target_fps() const { return target_fps_; }
    void set_target_fps(int fps) { target_fps_ = fps; }

    // Picture tuning, kept across restarts of the sensor until reboot.
    // brightness, contrast, saturation and ae_level run -2..2; wb_mode is
    // 0 auto, 1 sunny, 2 cloudy, 3 office, 4 home.
    struct Tuning {
        int brightness = 0;
        int contrast = 0;
        int saturation = 0;
        int ae_level = 0;
        int wb_mode = 0;
        int vflip;
        int hmirror;
    };
    const Tuning& tuning() const { return tuning_; }
    esp_err_t SetTuning(const Tuning& tuning);

    // A fixed XCLK instead of the channel's clean one; 0 = automatic.
    void set_clock_override(int xclk_hz) { clock_override_hz_ = xclk_hz; }
    int clock_override() const { return clock_override_hz_; }
    // Releases the sensor, its DMA and frame buffers (for a firmware update);
    // a capture waiting meanwhile fails. Initialize() starts it again.
    void Stop();
    bool ready() const { return ready_; }
    // Called every few seconds: starts the sensor again if its last start
    // failed (and Stop() was not called since).
    esp_err_t RetryIfFailed(int xclk_hz);
    // ESP_OK, or why the last start failed (for /status).
    esp_err_t last_error() const { return last_error_; }
    unsigned long retries() const { return retries_; }

    // Hands one fresh JPEG frame to `sink`; the frame is only valid during the
    // call and is returned to the driver afterwards.
    using FrameSink = esp_err_t (*)(const camera_fb_t& frame, void* context);
    esp_err_t CaptureJpeg(FrameSink sink, void* context);

    // White flash LED (GPIO 4 on the ESP32-CAM, where it is very bright and
    // power hungry; CONFIG_SESAME_CAM_FLASH_GPIO on ESP32-S3 boards, GPIO 1
    // on the ESP32-S3-CAM V1.1). Photos only. Fails without a flash GPIO.
    esp_err_t SetFlash(bool on);
    bool flash_on() const { return flash_on_; }
    // Strobe mode: brief pulses (50 ms on / 150 ms off), default off, auto-stops
    // after 30 s. Mutually exclusive with steady torch. Fails without a flash GPIO.
    esp_err_t SetStrobe(bool on);
    bool strobe_on() const { return strobe_on_.load(); }
    static int flash_gpio();
    // Called every second: switches off a flash or strobe left on for 30 s.
    void CheckTorchTimeout();

private:
    void ApplyTuning();
    esp_err_t InitializeLocked(int xclk_hz);
    void StopLocked();
    static void RecoverSccbBus();
    static void StrobeTimerCallback(void* arg);
    void StopStrobeInternal();

    // Serialises starting and stopping (HTTP /control, clock task).
    std::mutex lifecycle_mutex_;
    bool wanted_ = false;
    esp_err_t last_error_ = ESP_OK;
    unsigned long retries_ = 0;
    bool flash_configured_ = false;

    SemaphoreHandle_t mutex_ = nullptr;
    bool ready_ = false;
    int xclk_hz_ = kDefaultClockHz;
    framesize_t frame_size_;
    int quality_ = CONFIG_SESAME_CAM_JPEG_QUALITY;
    int clock_override_hz_ = 0;
    int target_fps_ = CONFIG_SESAME_CAM_TARGET_FPS;
    uint16_t sensor_pid_ = 0;
    Tuning tuning_;
    bool flash_on_ = false;
    int64_t flash_on_since_us_ = 0;
    std::atomic<bool> strobe_on_{false};
    std::atomic<bool> strobe_led_high_{false};
    int64_t strobe_on_since_us_ = 0;
    esp_timer_handle_t strobe_timer_ = nullptr;
    // Set once the sensor turned out to have no JPEG output.
    bool software_jpeg_ = false;
};

}  // namespace sesame
