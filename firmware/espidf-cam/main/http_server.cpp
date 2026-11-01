#include "http_server.hpp"

#include "crash_report.hpp"
#include "diagnostics.hpp"

#include <cstdio>
#include <cstring>

extern "C" {
#include "lwip/sockets.h"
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
        case ESP_RST_INT_WDT: return "int_wdt";    // interrupts blocked too long
        case ESP_RST_TASK_WDT: return "task_wdt";  // a task never yielded
        case ESP_RST_WDT: return "watchdog";       // other (RTC) watchdog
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
    StreamStats stream;
    {
        std::lock_guard<std::mutex> lock(self->stats_mutex_);
        stream = self->stream_stats_;
    }
    // `stream`: the last complete 5 s of video measured on the module (fps
    // sent, KB per frame, ms waiting for the sensor, ms sending), kept after
    // the viewer leaves; `active` says whether one is watching now.
    // `diag`: counters since boot, see Diagnostics. `crash`: the core dump
    // summary of the run before this one, or null (see crash_report.hpp).
    const Diagnostics& diag = g_diagnostics;
    char json[896];
    snprintf(json, sizeof(json),
             "{\"version\":\"%s\",\"camera\":%s,\"wifi\":\"%s\",\"ip\":\"%s\","
             "\"rssi\":%d,\"channel\":%u,\"xclk\":%d,\"uptime\":%lld,\"reset\":\"%s\","
             "\"stream\":{\"active\":%s,"
             "\"fps\":%.1f,\"kb\":%u,\"capture\":%u,\"send\":%u},\"diag\":{"
             "\"streams\":%lu,\"robotLink\":%s,\"linkLosses\":%lu,\"wifiDrops\":%lu,"
             "\"lastDropReason\":%u,\"wifiSuspends\":%lu},\"crash\":%s}",
             esp_app_get_description()->version, self->camera_.ready() ? "true" : "false",
             camlink::CameraWifiStateName(wifi.state), wifi.ip, wifi.rssi, wifi.channel,
             self->camera_.clock_hz() / 1000, esp_timer_get_time() / 1000000,
             ResetReasonName(esp_reset_reason()), diag.streaming ? "true" : "false", stream.fps, stream.kb_per_frame,
             stream.capture_ms, stream.send_ms,
             static_cast<unsigned long>(diag.stream_sessions.load()),
             diag.robot_linked ? "true" : "false",
             static_cast<unsigned long>(diag.robot_link_losses.load()),
             static_cast<unsigned long>(diag.wifi_drops.load()),
             static_cast<unsigned>(diag.last_drop_reason.load()),
             static_cast<unsigned long>(diag.wifi_suspends.load()), CrashReportJson());
    return SendJson(request, json);
}

void HttpServer::SetStreamStats(const StreamStats& stats) {
    std::lock_guard<std::mutex> lock(stats_mutex_);
    stream_stats_ = stats;
}

esp_err_t HttpServer::OtaHandler(httpd_req_t* request) {
    return Self(request)->ota_.HandleUpload(request);
}

// MJPEG (multipart/x-mixed-replace) until the viewer disconnects. The
// server has one worker task, so a second viewer waits for the first.
esp_err_t HttpServer::StreamHandler(httpd_req_t* request) {
    HttpServer* self = Self(request);
    Camera& camera = self->camera_;
    if (!camera.ready()) {
        return SendJson(request, "{\"error\":\"摄像头不可用\"}", "503 Service Unavailable");
    }
    // Every frame ends in small writes (chunk trailer, next part header).
    // With Nagle on they wait for the phone's delayed ACK, up to 200 ms
    // per frame, so send each write at once.
    const int nodelay = 1;
    setsockopt(httpd_req_to_sockfd(request), IPPROTO_TCP, TCP_NODELAY, &nodelay,
               sizeof(nodelay));
    char content_type[64];
    snprintf(content_type, sizeof(content_type), "multipart/x-mixed-replace;boundary=%s",
             kStreamBoundary);
    httpd_resp_set_type(request, content_type);
    httpd_resp_set_hdr(request, "Cache-Control", "no-store");
    httpd_resp_set_hdr(request, "Access-Control-Allow-Origin", "*");
    ESP_LOGI(kLogTag, "camera stream started");
    ++g_diagnostics.stream_sessions;
    g_diagnostics.streaming = true;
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
            const StreamStats window = {
                .fps = static_cast<float>(stats.frames * 1e6 / elapsed_us),
                .kb_per_frame = static_cast<unsigned>(stats.bytes / stats.frames / 1024),
                .capture_ms = static_cast<unsigned>(stats.capture_us / stats.frames / 1000),
                .send_ms = static_cast<unsigned>(stats.send_us / stats.frames / 1000)};
            self->SetStreamStats(window);
            ESP_LOGI(kLogTag, "stream: %.1f fps, %u KB/frame, capture %u ms, send %u ms",
                     window.fps, window.kb_per_frame, window.capture_ms, window.send_ms);
            stats = {request, esp_timer_get_time(), 0, 0, 0, 0, 0};
        }
    }
    ESP_LOGI(kLogTag, "camera stream stopped: %s", esp_err_to_name(error));
    g_diagnostics.streaming = false;
    // The connection is broken or the camera failed; close the socket.
    return ESP_FAIL;
}

}  // namespace sesame
