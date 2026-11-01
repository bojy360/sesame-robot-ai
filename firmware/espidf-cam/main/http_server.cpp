#include "http_server.hpp"

#include <cstdio>
#include <cstring>

extern "C" {
#include "esp_app_desc.h"
#include "esp_check.h"
#include "esp_log.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_cam_http";
constexpr uint16_t kStreamPort = 81;
constexpr char kStreamBoundary[] = "sesameframe";

esp_err_t SendJson(httpd_req_t* request, const char* json, const char* status = nullptr) {
    if (status != nullptr) httpd_resp_set_status(request, status);
    httpd_resp_set_type(request, "application/json");
    return httpd_resp_sendstr(request, json);
}

bool QueryValue(httpd_req_t* request, const char* key, char* output, size_t output_size) {
    const size_t length = httpd_req_get_url_query_len(request);
    if (length == 0 || length >= 128) return false;
    char query[128];
    if (httpd_req_get_url_query_str(request, query, sizeof(query)) != ESP_OK) return false;
    return httpd_query_key_value(query, key, output, output_size) == ESP_OK;
}

}  // namespace

const char* ResetReasonName(esp_reset_reason_t reason) {
    switch (reason) {
        case ESP_RST_POWERON: return "poweron";
        case ESP_RST_EXT: return "external";
        case ESP_RST_SW: return "software";
        case ESP_RST_PANIC: return "panic";
        case ESP_RST_INT_WDT:
        case ESP_RST_TASK_WDT:
        case ESP_RST_WDT: return "watchdog";
        case ESP_RST_DEEPSLEEP: return "deepsleep";
        // The 5V supply dipped, typically when servos on the same supply start.
        case ESP_RST_BROWNOUT: return "brownout";
        default: return "unknown";
    }
}

HttpServer* HttpServer::Self(httpd_req_t* request) {
    return static_cast<HttpServer*>(request->user_ctx);
}

esp_err_t HttpServer::Start() {
    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.max_uri_handlers = 4;
    ESP_RETURN_ON_ERROR(httpd_start(&server_, &config), kLogTag, "start httpd");
    const httpd_uri_t routes[] = {
        {.uri = "/capture", .method = HTTP_GET, .handler = CaptureHandler, .user_ctx = this},
        {.uri = "/status", .method = HTTP_GET, .handler = StatusHandler, .user_ctx = this},
        {.uri = "/ota", .method = HTTP_POST, .handler = OtaHandler, .user_ctx = this},
    };
    for (const httpd_uri_t& route : routes) {
        ESP_RETURN_ON_ERROR(httpd_register_uri_handler(server_, &route), kLogTag,
                            "register %s", route.uri);
    }

    httpd_config_t stream_config = HTTPD_DEFAULT_CONFIG();
    stream_config.server_port = kStreamPort;
    stream_config.ctrl_port = stream_config.ctrl_port + 1;
    stream_config.max_uri_handlers = 1;
    stream_config.max_open_sockets = 2;
    // Drop the viewer if Wi-Fi stalls instead of blocking the task forever.
    stream_config.send_wait_timeout = 3;
    stream_config.lru_purge_enable = true;
    ESP_RETURN_ON_ERROR(httpd_start(&stream_server_, &stream_config), kLogTag,
                        "start stream httpd");
    const httpd_uri_t stream = {
        .uri = "/stream", .method = HTTP_GET, .handler = StreamHandler, .user_ctx = this};
    ESP_RETURN_ON_ERROR(httpd_register_uri_handler(stream_server_, &stream), kLogTag,
                        "register /stream");
    ESP_LOGI(kLogTag, "serving /capture on port 80 and /stream on port %u", kStreamPort);
    return ESP_OK;
}

// One JPEG snapshot; `?flash=1` lights the flash LED for it.
esp_err_t HttpServer::CaptureHandler(httpd_req_t* request) {
    Camera& camera = Self(request)->camera_;
    if (!camera.ready()) {
        return SendJson(request, "{\"error\":\"摄像头不可用\"}", "503 Service Unavailable");
    }
    char flash[4];
    const bool use_flash = QueryValue(request, "flash", flash, sizeof(flash)) &&
                           strcmp(flash, "1") == 0 && !camera.flash_on();
    if (use_flash && camera.SetFlash(true) == ESP_OK) vTaskDelay(pdMS_TO_TICKS(150));
    const esp_err_t error = camera.CaptureJpeg(
        [](const camera_fb_t& frame, void* context) {
            auto* req = static_cast<httpd_req_t*>(context);
            httpd_resp_set_type(req, "image/jpeg");
            httpd_resp_set_hdr(req, "Cache-Control", "no-store");
            httpd_resp_set_hdr(req, "Content-Disposition", "inline; filename=capture.jpg");
            return httpd_resp_send(req, reinterpret_cast<const char*>(frame.buf), frame.len);
        },
        request);
    if (use_flash) camera.SetFlash(false);
    if (error == ESP_FAIL) {
        return SendJson(request, "{\"error\":\"拍照失败\"}", "500 Internal Server Error");
    }
    return error;
}

esp_err_t HttpServer::StatusHandler(httpd_req_t* request) {
    HttpServer* self = Self(request);
    const CameraWifiStatus wifi = self->wifi_.status();
    // `uptime` (s) and `reset` tell a reboot apart from a network stall:
    // "brownout" means the module's supply dipped.
    char json[288];
    snprintf(json, sizeof(json),
             "{\"version\":\"%s\",\"camera\":%s,\"wifi\":\"%s\",\"ip\":\"%s\","
             "\"rssi\":%d,\"uptime\":%lld,\"reset\":\"%s\"}",
             esp_app_get_description()->version, self->camera_.ready() ? "true" : "false",
             camlink::CameraWifiStateName(wifi.state), wifi.ip, wifi.rssi,
             esp_timer_get_time() / 1000000, ResetReasonName(esp_reset_reason()));
    return SendJson(request, json);
}

esp_err_t HttpServer::OtaHandler(httpd_req_t* request) {
    return Self(request)->ota_.HandleUpload(request);
}

// MJPEG (multipart/x-mixed-replace) until the viewer disconnects. The
// server has one worker task, so a second viewer waits for the first.
esp_err_t HttpServer::StreamHandler(httpd_req_t* request) {
    Camera& camera = Self(request)->camera_;
    if (!camera.ready()) {
        return SendJson(request, "{\"error\":\"摄像头不可用\"}", "503 Service Unavailable");
    }
    char content_type[64];
    snprintf(content_type, sizeof(content_type), "multipart/x-mixed-replace;boundary=%s",
             kStreamBoundary);
    httpd_resp_set_type(request, content_type);
    httpd_resp_set_hdr(request, "Cache-Control", "no-store");
    httpd_resp_set_hdr(request, "Access-Control-Allow-Origin", "*");
    ESP_LOGI(kLogTag, "camera stream started");
    // Logged every 5 s to tell a slow sensor (capture) from a slow link (send).
    struct Stats {
        httpd_req_t* request;
        int64_t window_start_us;
        int64_t capture_us;
        int64_t send_us;
        int64_t frame_ready_us;
        size_t bytes;
        unsigned frames;
    } stats = {request, esp_timer_get_time(), 0, 0, 0, 0, 0};
    esp_err_t error = ESP_OK;
    while (error == ESP_OK) {
        const int64_t capture_start_us = esp_timer_get_time();
        error = camera.CaptureJpeg(
            [](const camera_fb_t& frame, void* context) {
                auto* stats = static_cast<Stats*>(context);
                auto* req = stats->request;
                const int64_t send_start_us = esp_timer_get_time();
                stats->frame_ready_us = send_start_us;
                char header[96];
                const int length =
                    snprintf(header, sizeof(header),
                             "\r\n--%s\r\nContent-Type: image/jpeg\r\nContent-Length: %u\r\n\r\n",
                             kStreamBoundary, static_cast<unsigned>(frame.len));
                esp_err_t sent = httpd_resp_send_chunk(req, header, length);
                if (sent == ESP_OK) {
                    sent = httpd_resp_send_chunk(req, reinterpret_cast<const char*>(frame.buf),
                                                 frame.len);
                }
                stats->send_us += esp_timer_get_time() - send_start_us;
                stats->bytes += frame.len;
                ++stats->frames;
                return sent;
            },
            &stats);
        if (error != ESP_OK) break;
        stats.capture_us += stats.frame_ready_us - capture_start_us;
        const int64_t elapsed_us = esp_timer_get_time() - stats.window_start_us;
        if (elapsed_us >= 5 * 1000 * 1000 && stats.frames > 0) {
            ESP_LOGI(kLogTag, "stream: %.1f fps, %u KB/frame, capture %lld ms, send %lld ms",
                     stats.frames * 1e6 / elapsed_us,
                     static_cast<unsigned>(stats.bytes / stats.frames / 1024),
                     stats.capture_us / stats.frames / 1000, stats.send_us / stats.frames / 1000);
            stats = {request, esp_timer_get_time(), 0, 0, 0, 0, 0};
        }
    }
    ESP_LOGI(kLogTag, "camera stream stopped: %s", esp_err_to_name(error));
    // The connection is broken or the camera failed; close the socket.
    return ESP_FAIL;
}

}  // namespace sesame
