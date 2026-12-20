#include "camera_screen.hpp"

#include <algorithm>
#include <cstdio>
#include <cstring>

extern "C" {
#include "esp_heap_caps.h"
#include "esp_http_client.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "jpeg_decoder.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_cam_scr";
constexpr int kPanelSize = OledDisplay::kPanelPixels;
constexpr size_t kFrameBytes = static_cast<size_t>(kPanelSize) * kPanelSize * sizeof(uint16_t);
// Largest decoded intermediate frame we expect: 320x240 RGB565 (QVGA or VGA 1:2).
constexpr size_t kDecodeBufBytes = 400 * 300 * sizeof(uint16_t);
constexpr size_t kMaxHttpJpegBytes = 64 * 1024;
constexpr char kHoldName[] = "camera";
// Minimum yield between frames so BLE/Wi-Fi tasks always stay responsive.
constexpr uint32_t kMinYieldMs = 5;
constexpr int64_t kStatsPeriodUs = 5 * 1000 * 1000;

// Reads the image dimensions from a JPEG SOF0/SOF2 marker.
bool ParseJpegSize(const uint8_t* data, size_t len, int* width, int* height) {
    size_t i = 2;
    if (len < 4 || data[0] != 0xFF || data[1] != 0xD8) return false;
    while (i + 9 < len) {
        if (data[i] != 0xFF) {
            ++i;
            continue;
        }
        const uint8_t marker = data[i + 1];
        if (marker == 0xC0 || marker == 0xC2) {
            *height = (data[i + 5] << 8) | data[i + 6];
            *width = (data[i + 7] << 8) | data[i + 8];
            return *width > 0 && *height > 0;
        }
        if (marker == 0xD8 || marker == 0xD9 || marker == 0x01 ||
            (marker >= 0xD0 && marker <= 0xD7)) {
            i += 2;
            continue;
        }
        const size_t seg_len = (data[i + 2] << 8) | data[i + 3];
        if (seg_len < 2) return false;
        i += 2 + seg_len;
    }
    return false;
}

void FillFrame(void* context, int x0, int y0, int x1, int y1, uint16_t* pixels) {
    const auto* frame = static_cast<const uint16_t*>(context);
    const int width = x1 - x0 + 1;
    for (int y = y0; y <= y1; ++y) {
        memcpy(pixels + (y - y0) * width, frame + y * kPanelSize + x0,
               static_cast<size_t>(width) * sizeof(uint16_t));
    }
}

struct CaptureContext {
    CameraScreen* self;
    bool ok;
};

uint8_t* AllocPsram(size_t bytes) {
    auto* ptr = static_cast<uint8_t*>(heap_caps_malloc(bytes, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT));
    if (ptr == nullptr) ptr = static_cast<uint8_t*>(heap_caps_malloc(bytes, MALLOC_CAP_8BIT));
    return ptr;
}

}  // namespace

esp_err_t CameraScreen::SetEnabled(bool on) {
    if (!supported()) return ESP_ERR_NOT_SUPPORTED;
    if (!display_.ready()) return ESP_ERR_INVALID_STATE;
    if (on == enabled_.load()) {
        if (on) return faces_.HoldScreen(kHoldName);
        return ESP_OK;
    }
    if (!on) {
        enabled_.store(false);
        if (frame_ready_ != nullptr) xSemaphoreGive(frame_ready_);
        if (strcmp(faces_.CurrentFaceName(), kHoldName) == 0) {
            return faces_.EnterIdle();
        }
        return ESP_OK;
    }
    if (camera_link_ != nullptr) {
        const CameraLinkStatus status = camera_link_->status();
        if (!status.online || status.ip[0] == '\0') {
            ESP_LOGW(kLogTag, "camera screen rejected: ESP32-CAM offline");
            return ESP_ERR_NOT_FOUND;
        }
    }
    if (!EnsureFrameBuffer()) {
        ESP_LOGE(kLogTag, "camera screen rejected: out of memory");
        return ESP_ERR_NO_MEM;
    }
    if (frame_ready_ == nullptr) {
        frame_ready_ = xSemaphoreCreateBinary();
        if (frame_ready_ == nullptr) return ESP_ERR_NO_MEM;
    }
    const esp_err_t hold_err = faces_.HoldScreen(kHoldName);
    if (hold_err != ESP_OK) return hold_err;
    ready_slot_.store(-1);
    enabled_.store(true);
    if (camera_link_ != nullptr && fetch_task_ == nullptr) {
        // Fetch on core 0 alongside Wi-Fi/TCP while core 1 decodes and draws.
        if (xTaskCreatePinnedToCore(FetchTaskEntry, "sesame_cam_rx", 6144, this, 4, &fetch_task_,
                                    0) != pdPASS) {
            enabled_.store(false);
            faces_.EnterIdle();
            return ESP_ERR_NO_MEM;
        }
    }
    if (task_ == nullptr) {
        const BaseType_t core = portNUM_PROCESSORS > 1 ? 1 : 0;
        if (xTaskCreatePinnedToCore(TaskEntry, "sesame_cam_scr", 8192, this, 3, &task_, core) !=
            pdPASS) {
            enabled_.store(false);
            faces_.EnterIdle();
            return ESP_ERR_NO_MEM;
        }
    }
    return ESP_OK;
}

bool CameraScreen::EnsureFrameBuffer() {
    if (frame_buf_ == nullptr) frame_buf_ = reinterpret_cast<uint16_t*>(AllocPsram(kFrameBytes));
    if (frame_buf_ == nullptr) return false;
    if (decode_buf_ == nullptr) {
        decode_buf_ = reinterpret_cast<uint16_t*>(AllocPsram(kDecodeBufBytes));
    }
    if (decode_buf_ == nullptr) return false;
    if (camera_link_ != nullptr) {
        for (int i = 0; i < 2; ++i) {
            if (http_buf_[i] == nullptr) http_buf_[i] = AllocPsram(kMaxHttpJpegBytes);
            if (http_buf_[i] == nullptr) return false;
        }
    }
    return true;
}

bool CameraScreen::DecodeAndDraw(const uint8_t* jpeg, size_t len, int64_t* decode_us,
                                 int64_t* draw_us) {
    if (jpeg == nullptr || len == 0 || frame_buf_ == nullptr || decode_buf_ == nullptr) {
        return false;
    }
    int width = 320;
    int height = 240;
    ParseJpegSize(jpeg, len, &width, &height);
    esp_jpeg_image_scale_t scale = JPEG_IMAGE_SCALE_0;
    if (height > 960 || width > 1280) {
        scale = JPEG_IMAGE_SCALE_1_4;
    } else if (height > 360 || width > 400) {
        scale = JPEG_IMAGE_SCALE_1_2;
    }

    esp_jpeg_image_cfg_t cfg = {};
    cfg.indata = const_cast<uint8_t*>(jpeg);
    cfg.indata_size = static_cast<uint32_t>(len);
    cfg.outbuf = reinterpret_cast<uint8_t*>(decode_buf_);
    cfg.outbuf_size = kDecodeBufBytes;
    cfg.out_format = JPEG_IMAGE_FORMAT_RGB565;
    cfg.out_scale = scale;
    // ST7789 expects big-endian RGB565.
    cfg.flags.swap_color_bytes = 1;

    const int64_t t0 = esp_timer_get_time();
    esp_jpeg_image_output_t out = {};
    const esp_err_t decode_err = esp_jpeg_decode(&cfg, &out);
    const int64_t t1 = esp_timer_get_time();
    if (decode_err != ESP_OK) {
        ESP_LOGW(kLogTag, "jpeg decode failed: %s", esp_err_to_name(decode_err));
        return false;
    }

    // Center-crop into 240x240 and rotate 90 deg CCW so the sideways-mounted
    // camera module appears upright on the front TFT: (x, y) -> (y, 239 - x).
    const int src_w = out.width;
    const int src_h = out.height;
    const int copy_w = std::min(src_w, kPanelSize);
    const int copy_h = std::min(src_h, kPanelSize);
    if (copy_w < kPanelSize || copy_h < kPanelSize) {
        memset(frame_buf_, 0, kFrameBytes);
    }
    const int src_x0 = (src_w - copy_w) / 2;
    const int src_y0 = (src_h - copy_h) / 2;
    const int dst_x0 = (kPanelSize - copy_h) / 2;
    const int dst_y0 = (kPanelSize - copy_w) / 2;
    for (int y = 0; y < copy_h; ++y) {
        const uint16_t* src_row = decode_buf_ + (src_y0 + y) * src_w + src_x0;
        const int dst_x = dst_x0 + y;
        for (int x = 0; x < copy_w; ++x) {
            const int dst_y = dst_y0 + (copy_w - 1 - x);
            frame_buf_[dst_y * kPanelSize + dst_x] = src_row[x];
        }
    }

    // Re-check right before touching the SPI display.
    if (!enabled_.load() || strcmp(faces_.CurrentFaceName(), kHoldName) != 0) return false;
    const int64_t t2 = esp_timer_get_time();
    const esp_err_t draw_err =
        display_.DrawRegion(0, 0, kPanelSize - 1, kPanelSize - 1, FillFrame, frame_buf_);
    const int64_t t3 = esp_timer_get_time();
    if (decode_us != nullptr) *decode_us = t1 - t0;
    if (draw_us != nullptr) *draw_us = t3 - t2;
    return draw_err == ESP_OK;
}

bool CameraScreen::RenderLocalFrame() {
    CaptureContext ctx = {.self = this, .ok = false};
    const esp_err_t err = camera_.CaptureJpeg(
        [](const camera_fb_t& frame, void* context) -> esp_err_t {
            auto* c = static_cast<CaptureContext*>(context);
            c->ok = c->self->DecodeAndDraw(frame.buf, frame.len, nullptr, nullptr);
            return c->ok ? ESP_OK : ESP_FAIL;
        },
        &ctx);
    return err == ESP_OK && ctx.ok;
}

bool CameraScreen::FetchRemoteFrame(uint8_t* dst, size_t max_len, size_t* out_len,
                                    int64_t* fetch_us) {
    *out_len = 0;
    const CameraLinkStatus status = camera_link_->status();
    if (!status.online || status.ip[0] == '\0') {
        ESP_LOGW(kLogTag, "remote frame skipped: ESP32-CAM offline");
        return false;
    }

    auto* client = static_cast<esp_http_client_handle_t>(http_client_);
    if (client == nullptr || strcmp(http_ip_, status.ip) != 0) {
        if (client != nullptr) {
            esp_http_client_cleanup(client);
            http_client_ = nullptr;
        }
        char url[64];
        snprintf(url, sizeof(url), "http://%s/capture", status.ip);
        esp_http_client_config_t config = {};
        config.url = url;
        config.timeout_ms = 2000;
        config.keep_alive_enable = true;
        config.buffer_size = 16384;
        client = esp_http_client_init(&config);
        if (client == nullptr) return false;
        http_client_ = client;
        strlcpy(http_ip_, status.ip, sizeof(http_ip_));
    }

    const int64_t t0 = esp_timer_get_time();
    size_t total = 0;
    esp_err_t err = esp_http_client_open(client, 0);
    if (err == ESP_OK) {
        const int64_t content_len = esp_http_client_fetch_headers(client);
        const int status_code = esp_http_client_get_status_code(client);
        if (status_code == 200 && content_len <= static_cast<int64_t>(max_len)) {
            while (total < max_len) {
                const int read = esp_http_client_read(
                    client, reinterpret_cast<char*>(dst + total), max_len - total);
                if (read <= 0) break;
                total += static_cast<size_t>(read);
            }
        } else {
            ESP_LOGW(kLogTag, "GET /capture failed: HTTP %d, content_len=%lld", status_code,
                     static_cast<long long>(content_len));
            esp_http_client_close(client);
        }
    } else {
        ESP_LOGW(kLogTag, "open /capture failed: %s", esp_err_to_name(err));
        esp_http_client_cleanup(client);
        http_client_ = nullptr;
        http_ip_[0] = '\0';
    }
    *fetch_us = esp_timer_get_time() - t0;
    *out_len = total;
    return total > 0;
}

void CameraScreen::FetchTaskEntry(void* context) {
    static_cast<CameraScreen*>(context)->FetchLoop();
}

void CameraScreen::FetchLoop() {
    int consecutive_failures = 0;
    constexpr int kMaxConsecutiveFailures = 6;
    while (enabled_.load()) {
        const int slot = write_slot_;
        size_t len = 0;
        int64_t fetch_us = 0;
        if (FetchRemoteFrame(http_buf_[slot], kMaxHttpJpegBytes, &len, &fetch_us)) {
            consecutive_failures = 0;
            slot_len_[slot] = len;
            slot_fetch_us_[slot] = fetch_us;
            ready_slot_.store(slot);
            write_slot_ = slot ^ 1;
            xSemaphoreGive(frame_ready_);
        } else if (++consecutive_failures >= kMaxConsecutiveFailures) {
            ESP_LOGW(kLogTag, "camera screen stopping after %d failed fetches",
                     consecutive_failures);
            enabled_.store(false);
            if (strcmp(faces_.CurrentFaceName(), kHoldName) == 0) faces_.EnterIdle();
            xSemaphoreGive(frame_ready_);
            break;
        } else {
            vTaskDelay(pdMS_TO_TICKS(200));
        }
    }
    if (http_client_ != nullptr) {
        esp_http_client_cleanup(static_cast<esp_http_client_handle_t>(http_client_));
        http_client_ = nullptr;
        http_ip_[0] = '\0';
    }
    fetch_task_ = nullptr;
    vTaskDelete(nullptr);
}

void CameraScreen::TaskEntry(void* context) {
    static_cast<CameraScreen*>(context)->TaskLoop();
}

void CameraScreen::TaskLoop() {
    ESP_LOGI(kLogTag, "camera screen started");
    for (int i = 0; i < 40 && enabled_.load(); ++i) {
        if (strcmp(faces_.CurrentFaceName(), kHoldName) == 0) break;
        vTaskDelay(pdMS_TO_TICKS(10));
    }
    int64_t stats_start_us = esp_timer_get_time();
    int64_t sum_fetch_us = 0;
    int64_t sum_decode_us = 0;
    int64_t sum_draw_us = 0;
    uint32_t stats_frames = 0;
    while (enabled_.load()) {
        if (strcmp(faces_.CurrentFaceName(), kHoldName) != 0) {
            ESP_LOGI(kLogTag, "camera screen yielded to %s", faces_.CurrentFaceName());
            enabled_.store(false);
            break;
        }
        bool ok = false;
        int64_t fetch_us = 0;
        int64_t decode_us = 0;
        int64_t draw_us = 0;
        if (camera_link_ != nullptr) {
            if (xSemaphoreTake(frame_ready_, pdMS_TO_TICKS(200)) != pdTRUE) continue;
            if (!enabled_.load()) break;
            const int slot = ready_slot_.exchange(-1);
            if (slot < 0) continue;
            fetch_us = slot_fetch_us_[slot];
            ok = DecodeAndDraw(http_buf_[slot], slot_len_[slot], &decode_us, &draw_us);
        } else {
            ok = RenderLocalFrame();
        }
        if (ok) {
            ++stats_frames;
            sum_fetch_us += fetch_us;
            sum_decode_us += decode_us;
            sum_draw_us += draw_us;
            const int64_t now_us = esp_timer_get_time();
            if (now_us - stats_start_us >= kStatsPeriodUs) {
                ESP_LOGI(kLogTag,
                         "camera screen: %.1f fps (fetch %.0fms, decode %.0fms, draw %.0fms)",
                         stats_frames * 1e6 / (now_us - stats_start_us),
                         sum_fetch_us / 1000.0 / stats_frames,
                         sum_decode_us / 1000.0 / stats_frames,
                         sum_draw_us / 1000.0 / stats_frames);
                stats_start_us = now_us;
                sum_fetch_us = 0;
                sum_decode_us = 0;
                sum_draw_us = 0;
                stats_frames = 0;
            }
        }
        vTaskDelay(pdMS_TO_TICKS(kMinYieldMs));
    }
    ESP_LOGI(kLogTag, "camera screen stopped");
    task_ = nullptr;
    vTaskDelete(nullptr);
}

}  // namespace sesame
