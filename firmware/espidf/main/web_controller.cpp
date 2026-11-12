#include "web_controller.hpp"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "../../captive-portal.h"
#include "json_fields.hpp"
#include "wifi_manager.hpp"

extern "C" {
#include "esp_check.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "lwip/sockets.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_web";
constexpr uint16_t kStreamPort = 81;
constexpr char kStreamBoundary[] = "sesameframe";

esp_err_t SendJson(httpd_req_t* request, const char* json, const char* status = nullptr) {
    if (status != nullptr) httpd_resp_set_status(request, status);
    httpd_resp_set_type(request, "application/json");
    return httpd_resp_sendstr(request, json);
}

bool QueryValue(httpd_req_t* request, const char* key, char* output, size_t output_size) {
    const size_t length = httpd_req_get_url_query_len(request);
    if (length == 0 || length >= 256) return false;
    char query[256];
    if (httpd_req_get_url_query_str(request, query, sizeof(query)) != ESP_OK) return false;
    return httpd_query_key_value(query, key, output, output_size) == ESP_OK;
}

// Reads a small POST body into `body` (NUL-terminated); false if it is
// empty, too large or the connection fails.
bool ReadBody(httpd_req_t* request, char* body, size_t size) {
    if (request->content_len <= 0 || static_cast<size_t>(request->content_len) >= size) {
        return false;
    }
    size_t received = 0;
    while (received < static_cast<size_t>(request->content_len)) {
        const int result = httpd_req_recv(request, body + received,
                                          request->content_len - received);
        if (result <= 0) return false;
        received += result;
    }
    body[received] = '\0';
    return true;
}

bool ParseIntQuery(httpd_req_t* request, const char* key, int* value) {
    char text[16];
    if (!QueryValue(request, key, text, sizeof(text))) return false;
    char* end = nullptr;
    const long parsed = strtol(text, &end, 10);
    if (end == text || *end != '\0') return false;
    *value = static_cast<int>(parsed);
    return true;
}

}  // namespace

WebController* WebController::Self(httpd_req_t* request) {
    return static_cast<WebController*>(request->user_ctx);
}

esp_err_t WebController::Start() {
    // Served on the robot's LAN address once Wi-Fi is provisioned over BLE.
    ESP_RETURN_ON_ERROR(StartHttpServer(), kLogTag, "start HTTP server");
    ESP_LOGI(kLogTag, "H5 controller ready on the robot's Wi-Fi address");
    if (camera_.ready()) {
        const esp_err_t error = StartStreamServer();
        if (error == ESP_OK) {
            ESP_LOGI(kLogTag, "camera stream on port %u at /stream", kStreamPort);
        } else {
            ESP_LOGW(kLogTag, "camera stream unavailable: %s", esp_err_to_name(error));
        }
    }
    return ESP_OK;
}

esp_err_t WebController::StartStreamServer() {
    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.server_port = kStreamPort;
    config.ctrl_port = config.ctrl_port + 1;
    config.max_uri_handlers = 1;
    config.max_open_sockets = 2;
    // Drop the viewer if Wi-Fi stalls instead of blocking the task forever.
    config.send_wait_timeout = 3;
    config.lru_purge_enable = true;
    ESP_RETURN_ON_ERROR(httpd_start(&stream_server_, &config), kLogTag, "start stream httpd");
    const httpd_uri_t route = {
        .uri = "/stream", .method = HTTP_GET, .handler = StreamHandler, .user_ctx = this};
    return httpd_register_uri_handler(stream_server_, &route);
}

esp_err_t WebController::StartHttpServer() {
    const esp_timer_create_args_t timer_args = {
        .callback = DriveWatchdog,
        .arg = this,
        .dispatch_method = ESP_TIMER_TASK,
        .name = "drive_watchdog",
        .skip_unhandled_events = true,
    };
    ESP_RETURN_ON_ERROR(esp_timer_create(&timer_args, &drive_timer_), kLogTag,
                        "create drive watchdog");
    ESP_RETURN_ON_ERROR(esp_timer_start_periodic(drive_timer_, 100 * 1000), kLogTag,
                        "start drive watchdog");

    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.max_uri_handlers = 16;
    config.stack_size = 8192;
    config.uri_match_fn = httpd_uri_match_wildcard;
    ESP_RETURN_ON_ERROR(httpd_start(&server_, &config), kLogTag, "start httpd");

    const httpd_uri_t routes[] = {
        {.uri = "/", .method = HTTP_GET, .handler = RootHandler, .user_ctx = this},
        {.uri = "/cmd", .method = HTTP_GET, .handler = CommandHandler, .user_ctx = this},
        {.uri = "/getSettings", .method = HTTP_GET, .handler = GetSettingsHandler, .user_ctx = this},
        {.uri = "/setSettings", .method = HTTP_GET, .handler = SetSettingsHandler, .user_ctx = this},
        {.uri = "/api/status", .method = HTTP_GET, .handler = StatusHandler, .user_ctx = this},
        {.uri = "/api/command", .method = HTTP_POST, .handler = ApiCommandHandler, .user_ctx = this},
        {.uri = "/api/drive", .method = HTTP_POST, .handler = DriveHandler, .user_ctx = this},
        {.uri = "/api/gimbal", .method = HTTP_POST, .handler = GimbalHandler, .user_ctx = this},
        {.uri = "/capture", .method = HTTP_GET, .handler = CaptureHandler, .user_ctx = this},
        {.uri = "/api/wifi/status", .method = HTTP_GET, .handler = WifiStatusHandler, .user_ctx = this},
        {.uri = "/api/wifi/scan", .method = HTTP_GET, .handler = WifiUnsupportedHandler, .user_ctx = this},
        {.uri = "/api/wifi/connect", .method = HTTP_POST, .handler = WifiUnsupportedHandler, .user_ctx = this},
        {.uri = "/*", .method = HTTP_GET, .handler = CaptiveFallbackHandler, .user_ctx = this},
    };
    for (const httpd_uri_t& route : routes) {
        ESP_RETURN_ON_ERROR(httpd_register_uri_handler(server_, &route), kLogTag,
                            "register %s", route.uri);
    }
    return ESP_OK;
}

esp_err_t WebController::RootHandler(httpd_req_t* request) {
    httpd_resp_set_type(request, "text/html; charset=utf-8");
    httpd_resp_set_hdr(request, "Cache-Control", "no-store");
    return httpd_resp_send(request, index_html, HTTPD_RESP_USE_STRLEN);
}

esp_err_t WebController::CaptiveFallbackHandler(httpd_req_t* request) {
    if (strncmp(request->uri, "/api/", 5) == 0) {
        return SendJson(request, "{\"error\":\"未找到请求的资源\"}", "404 Not Found");
    }
    return RootHandler(request);
}

esp_err_t WebController::SendBatteryLow(httpd_req_t* request) {
    return SendJson(request, "{\"error\":\"电量过低，请先充电\",\"code\":\"battery_low\"}",
                    "503 Service Unavailable");
}

esp_err_t WebController::SubmitNamed(const char* name, const char* face_override) {
    MotionCommand command;
    if (!ParseMotionCommand(name, &command)) return ESP_ERR_NOT_FOUND;
    MotionRequest request{command, Joint::R1, 90};
    if (face_override != nullptr) {
        strlcpy(request.face_override, face_override, sizeof(request.face_override));
    }
    return motion_.Submit(request);
}

esp_err_t WebController::CommandHandler(httpd_req_t* request) {
    WebController* self = Self(request);
    char value[32];
    esp_err_t error = ESP_ERR_INVALID_ARG;
    if (QueryValue(request, "stop", value, sizeof(value))) {
        error = self->motion_.Submit({MotionCommand::Stop, Joint::R1, 90});
    } else if (QueryValue(request, "pose", value, sizeof(value)) ||
               QueryValue(request, "go", value, sizeof(value))) {
        error = self->SubmitNamed(value);
    } else {
        char motor[16];
        int angle = 0;
        if (QueryValue(request, "motor", motor, sizeof(motor)) &&
            ParseIntQuery(request, "value", &angle) && angle >= 0 && angle <= 180) {
            Joint joint;
            char* end = nullptr;
            const long one_based = strtol(motor, &end, 10);
            if (end != motor && *end == '\0' && one_based >= 1 && one_based <= 8) {
                joint = static_cast<Joint>(one_based - 1);
                error = self->motion_.Submit(
                    {MotionCommand::SetJoint, joint, static_cast<int16_t>(angle)});
            } else if (ParseJoint(motor, &joint)) {
                error = self->motion_.Submit(
                    {MotionCommand::SetJoint, joint, static_cast<int16_t>(angle)});
            }
        }
    }
    if (error == ESP_OK) {
        httpd_resp_set_type(request, "text/plain");
        return httpd_resp_sendstr(request, "OK");
    }
    if (error == ESP_ERR_NOT_ALLOWED) return SendBatteryLow(request);
    return SendJson(request, "{\"error\":\"命令或参数无效\"}",
                    "400 Bad Request");
}

esp_err_t WebController::GetSettingsHandler(httpd_req_t* request) {
    WebController* self = Self(request);
    char json[160];
    snprintf(json, sizeof(json),
             "{\"frameDelay\":%lu,\"walkCycles\":%u,\"motorCurrentDelay\":%lu,\"faceFps\":8}",
             static_cast<unsigned long>(self->motion_.frame_delay_ms()),
             self->motion_.walk_cycles(),
             static_cast<unsigned long>(self->motion_.servo_stagger_ms()));
    return SendJson(request, json);
}

esp_err_t WebController::SetSettingsHandler(httpd_req_t* request) {
    WebController* self = Self(request);
    int frame_delay = static_cast<int>(self->motion_.frame_delay_ms());
    int walk_cycles = self->motion_.walk_cycles();
    int stagger = static_cast<int>(self->motion_.servo_stagger_ms());
    int parsed = 0;
    if (ParseIntQuery(request, "frameDelay", &parsed)) frame_delay = parsed;
    if (ParseIntQuery(request, "walkCycles", &parsed)) walk_cycles = parsed;
    if (ParseIntQuery(request, "motorCurrentDelay", &parsed)) stagger = parsed;
    frame_delay = std::clamp(frame_delay, 20, 2000);
    walk_cycles = std::clamp(walk_cycles, 1, 50);
    stagger = std::clamp(stagger, 0, 250);
    self->motion_.SetTiming(frame_delay, static_cast<uint8_t>(walk_cycles), stagger);
    httpd_resp_set_type(request, "text/plain");
    return httpd_resp_sendstr(request, "OK");
}

esp_err_t WebController::StatusHandler(httpd_req_t* request) {
    WebController* self = Self(request);
    const WifiStatus wifi = self->wifi_.status();
    // With an ESP32-CAM module, `camera` means it is online and `camIp` is
    // where it serves /capture and :81/stream.
    CameraLinkStatus camera_link;
    if (self->camera_link_ != nullptr) camera_link = self->camera_link_->status();
    char cam_ip[32] = "";
    if (self->camera_link_ != nullptr) {
        snprintf(cam_ip, sizeof(cam_ip), "\"camIp\":\"%s\",", camera_link.ip);
    }
    const bool camera_ready =
        self->camera_link_ != nullptr ? camera_link.ip[0] != '\0' : self->camera_.ready();
    char json[640];
    int length = snprintf(json, sizeof(json),
                          "{\"currentCommand\":\"%s\",\"currentFace\":\"%s\","
                          "\"networkConnected\":%s,\"ip\":\"%s\",\"camera\":%s,%s"
                          "\"pan\":%d,\"tilt\":%d,\"joints\":[",
                          self->motion_.CurrentCommandName(), self->faces_.CurrentFaceName(),
                          wifi.state == WifiState::Connected ? "true" : "false", wifi.ip,
                          camera_ready ? "true" : "false", cam_ip,
                          self->gimbal_.Angle(GimbalAxis::Pan),
                          self->gimbal_.Angle(GimbalAxis::Tilt));
    // Same order and meaning as the BLE `joints` event (-1: output off).
    for (size_t i = 0; i < kJointCount && length < static_cast<int>(sizeof(json)); ++i) {
        length += snprintf(json + length, sizeof(json) - length, "%s%d", i == 0 ? "" : ",",
                           self->servos_.LastLogicalAngle(static_cast<Joint>(i)));
    }
    if (length < static_cast<int>(sizeof(json))) {
        length += snprintf(json + length, sizeof(json) - length, "]");
    }
    // Same fields as the BLE `battery` event; absent without a BQ25798.
    if (self->power_.present() && length < static_cast<int>(sizeof(json))) {
        length += snprintf(json + length, sizeof(json) - length, ",\"battery\":{");
        if (length < static_cast<int>(sizeof(json))) {
            length += FormatPowerFields(self->power_.status(), json + length,
                                        sizeof(json) - length);
        }
        if (length < static_cast<int>(sizeof(json))) {
            length += snprintf(json + length, sizeof(json) - length, "}");
        }
    }
    if (length < static_cast<int>(sizeof(json))) {
        snprintf(json + length, sizeof(json) - length, "}");
    }
    return SendJson(request, json);
}

esp_err_t WebController::ApiCommandHandler(httpd_req_t* request) {
    char body[512];
    if (!ReadBody(request, body, sizeof(body))) {
        return SendJson(request, "{\"error\":\"请求内容长度无效\"}", "400 Bad Request");
    }
    WebController* self = Self(request);
    char command[32] = {};
    char face[32] = {};
    const bool has_command = ExtractJsonString(body, "command", command, sizeof(command));
    const bool has_face = ExtractJsonString(body, "face", face, sizeof(face));
    if (!has_command && !has_face) {
        return SendJson(request, "{\"error\":\"缺少 command 或 face 字段\"}",
                        "400 Bad Request");
    }
    if (has_face && !self->faces_.HasFace(face)) {
        return SendJson(request, "{\"error\":\"表情不存在\"}", "400 Bad Request");
    }
    if (has_face && !self->faces_.ready()) {
        return SendJson(request, "{\"error\":\"显示器不可用\"}",
                        "503 Service Unavailable");
    }
    if (has_command) {
        const esp_err_t error = self->SubmitNamed(command, has_face ? face : nullptr);
        if (error == ESP_ERR_NOT_ALLOWED) return SendBatteryLow(request);
        if (error != ESP_OK) {
            return SendJson(request, "{\"error\":\"命令无法识别\"}", "400 Bad Request");
        }
    }
    if (!has_command && self->faces_.SetFace(face) != ESP_OK) {
        return SendJson(request, "{\"error\":\"显示器不可用\"}", "503 Service Unavailable");
    }
    return SendJson(request, "{\"status\":\"ok\"}");
}

// Hold-to-walk for remote cockpits: {"move":"forward|backward|left|right|stop"}.
// A move walks until "stop", another command, or kDriveTimeoutMs without a
// refresh; repeating the current move only refreshes the deadline, so the
// gait continues without restarting.
esp_err_t WebController::DriveHandler(httpd_req_t* request) {
    char body[96];
    char move[16] = {};
    MotionCommand command = MotionCommand::Stop;
    if (!ReadBody(request, body, sizeof(body)) ||
        !ExtractJsonString(body, "move", move, sizeof(move)) ||
        !ParseMotionCommand(move, &command) ||
        (command != MotionCommand::Stop && command != MotionCommand::Forward &&
         command != MotionCommand::Backward && command != MotionCommand::Left &&
         command != MotionCommand::Right)) {
        return SendJson(request, "{\"error\":\"move 无效\"}", "400 Bad Request");
    }
    WebController* self = Self(request);
    self->drive_deadline_us_ = esp_timer_get_time() + kDriveTimeoutMs * 1000LL;
    // Another controller (App, serial) may have replaced the walk meanwhile.
    const bool walking = self->drive_move_ == command && command != MotionCommand::Stop &&
                         strcmp(self->motion_.CurrentCommandName(), move) == 0;
    if (!walking) {
        MotionRequest motion{command, Joint::R1, 90};
        motion.walk_cycles = MotionRequest::kWalkUntilStopped;
        const esp_err_t error = self->motion_.Submit(motion);
        if (error == ESP_ERR_NOT_ALLOWED) return SendBatteryLow(request);
        if (error != ESP_OK) {
            return SendJson(request, "{\"error\":\"机器人忙\"}", "503 Service Unavailable");
        }
        self->drive_move_ = command;
    }
    return SendJson(request, "{\"status\":\"ok\"}");
}

void WebController::DriveWatchdog(void* context) {
    auto* self = static_cast<WebController*>(context);
    const MotionCommand move = self->drive_move_;
    if (move == MotionCommand::Stop || esp_timer_get_time() < self->drive_deadline_us_) {
        return;
    }
    self->drive_move_ = MotionCommand::Stop;
    // Only stop the walk this API started; the App may have taken over.
    if (strcmp(self->motion_.CurrentCommandName(), MotionCommandName(move)) == 0) {
        ESP_LOGW(kLogTag, "drive not refreshed for %u ms; stopping",
                 static_cast<unsigned>(kDriveTimeoutMs));
        self->motion_.Submit({MotionCommand::Stop, Joint::R1, 90});
    }
}

// Same request fields and error codes as the BLE `gimbal` operation.
esp_err_t WebController::GimbalHandler(httpd_req_t* request) {
    char body[128];
    if (!ReadBody(request, body, sizeof(body))) {
        return SendJson(request, "{\"error\":\"bad_request\"}", "400 Bad Request");
    }
    WebController* self = Self(request);
    const char* error = !self->servos_.ready()         ? "driver_unavailable"
                        : self->motion_.power_locked() ? "battery_low"
                                                       : self->gimbal_.ApplyJson(body);
    char json[64];
    if (error != nullptr) {
        snprintf(json, sizeof(json), "{\"error\":\"%s\"}", error);
        return SendJson(request, json,
                        strcmp(error, "bad_request") == 0 ? "400 Bad Request"
                                                          : "503 Service Unavailable");
    }
    snprintf(json, sizeof(json), "{\"pan\":%d,\"tilt\":%d}",
             self->gimbal_.Angle(GimbalAxis::Pan), self->gimbal_.Angle(GimbalAxis::Tilt));
    return SendJson(request, json);
}

// One JPEG snapshot from the OV2640; `?flash=1` lights the fill LEDs for it.
// With an ESP32-CAM module the request is redirected to the module.
esp_err_t WebController::CaptureHandler(httpd_req_t* request) {
    if (CameraLink* link = Self(request)->camera_link_; link != nullptr) {
        const CameraLinkStatus camera = link->status();
        if (camera.ip[0] == '\0') {
            return SendJson(request, "{\"error\":\"摄像头模块未上线\"}",
                            "503 Service Unavailable");
        }
        char flash[4];
        const bool use_flash =
            QueryValue(request, "flash", flash, sizeof(flash)) && strcmp(flash, "1") == 0;
        char location[64];
        snprintf(location, sizeof(location), "http://%s/capture%s", camera.ip,
                 use_flash ? "?flash=1" : "");
        httpd_resp_set_status(request, "307 Temporary Redirect");
        httpd_resp_set_hdr(request, "Location", location);
        httpd_resp_set_hdr(request, "Cache-Control", "no-store");
        return httpd_resp_send(request, nullptr, 0);
    }
    CameraController& camera = Self(request)->camera_;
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

// MJPEG (multipart/x-mixed-replace) until the viewer disconnects. The
// server has one worker task, so a second viewer waits for the first.
esp_err_t WebController::StreamHandler(httpd_req_t* request) {
    CameraController& camera = Self(request)->camera_;
    char content_type[64];
    snprintf(content_type, sizeof(content_type), "multipart/x-mixed-replace;boundary=%s",
             kStreamBoundary);
    httpd_resp_set_type(request, content_type);
    httpd_resp_set_hdr(request, "Cache-Control", "no-store");
    httpd_resp_set_hdr(request, "Access-Control-Allow-Origin", "*");
    // Every frame ends in small writes (chunk trailer, next part header).
    // With Nagle on they wait for the viewer's delayed ACK, up to 200 ms
    // per frame, so send each write at once.
    const int nodelay = 1;
    setsockopt(httpd_req_to_sockfd(request), IPPROTO_TCP, TCP_NODELAY, &nodelay,
               sizeof(nodelay));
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

// Same shape as the Arduino firmware so the shared H5 page can display it.
esp_err_t WebController::WifiStatusHandler(httpd_req_t* request) {
    const WifiStatus wifi = Self(request)->wifi_.status();
    char ssid[200];
    if (!EscapeJsonString(wifi.ssid, ssid, sizeof(ssid))) ssid[0] = '\0';
    char json[400];
    snprintf(json, sizeof(json),
             "{\"connected\":%s,\"connecting\":%s,\"ssid\":\"%s\",\"ip\":\"%s\","
             "\"mdns\":false,\"state\":\"%s\",\"lastError\":\"%s\"}",
             wifi.state == WifiState::Connected ? "true" : "false",
             wifi.state == WifiState::Connecting ? "true" : "false", ssid, wifi.ip,
             WifiStateName(wifi.state),
             wifi.state == WifiState::Failed ? "无法连接，请在 App 中重新蓝牙配网" : "");
    return SendJson(request, json);
}

esp_err_t WebController::WifiUnsupportedHandler(httpd_req_t* request) {
    return SendJson(request,
                    "{\"success\":false,\"error\":\"请使用 App 蓝牙配网\"}",
                    "501 Not Implemented");
}

}  // namespace sesame
