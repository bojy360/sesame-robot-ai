#include "web_controller.hpp"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "../../captive-portal.h"

extern "C" {
#include "esp_check.h"
#include "esp_event.h"
#include "esp_log.h"
#include "esp_netif.h"
#include "esp_wifi.h"
#include "nvs_flash.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_web";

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

bool ParseIntQuery(httpd_req_t* request, const char* key, int* value) {
    char text[16];
    if (!QueryValue(request, key, text, sizeof(text))) return false;
    char* end = nullptr;
    const long parsed = strtol(text, &end, 10);
    if (end == text || *end != '\0') return false;
    *value = static_cast<int>(parsed);
    return true;
}

bool ExtractJsonString(const char* json, const char* key, char* output, size_t output_size) {
    if (json == nullptr || key == nullptr || output == nullptr || output_size == 0) return false;
    char pattern[48];
    if (snprintf(pattern, sizeof(pattern), "\"%s\"", key) >= static_cast<int>(sizeof(pattern))) {
        return false;
    }
    const char* cursor = strstr(json, pattern);
    if (cursor == nullptr) return false;
    cursor += strlen(pattern);
    while (*cursor == ' ' || *cursor == '\t' || *cursor == '\r' || *cursor == '\n') ++cursor;
    if (*cursor++ != ':') return false;
    while (*cursor == ' ' || *cursor == '\t' || *cursor == '\r' || *cursor == '\n') ++cursor;
    if (*cursor++ != '\"') return false;
    size_t written = 0;
    while (*cursor != '\0' && *cursor != '\"') {
        // Commands are identifiers; reject escapes and control characters instead of
        // implementing a general-purpose JSON decoder here.
        if (*cursor == '\\' || static_cast<unsigned char>(*cursor) < 0x20 ||
            written + 1 >= output_size) return false;
        output[written++] = *cursor++;
    }
    if (*cursor != '\"') return false;
    output[written] = '\0';
    return written > 0;
}

}  // namespace

WebController* WebController::Self(httpd_req_t* request) {
    return static_cast<WebController*>(request->user_ctx);
}

esp_err_t WebController::Start() {
    ESP_RETURN_ON_ERROR(StartAccessPoint(), kLogTag, "start access point");
    ESP_RETURN_ON_ERROR(StartHttpServer(), kLogTag, "start HTTP server");
    ESP_LOGI(kLogTag, "H5 controller: WiFi '%s', http://192.168.4.1", kApSsid);
    return ESP_OK;
}

esp_err_t WebController::StartAccessPoint() {
    esp_err_t error = nvs_flash_init();
    if (error == ESP_ERR_NVS_NO_FREE_PAGES || error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_RETURN_ON_ERROR(nvs_flash_erase(), kLogTag, "erase incompatible NVS");
        error = nvs_flash_init();
    }
    ESP_RETURN_ON_ERROR(error, kLogTag, "initialize NVS");
    ESP_RETURN_ON_ERROR(esp_netif_init(), kLogTag, "initialize network interface");
    error = esp_event_loop_create_default();
    if (error != ESP_OK && error != ESP_ERR_INVALID_STATE) return error;
    if (esp_netif_create_default_wifi_ap() == nullptr) return ESP_FAIL;

    wifi_init_config_t init_config = WIFI_INIT_CONFIG_DEFAULT();
    ESP_RETURN_ON_ERROR(esp_wifi_init(&init_config), kLogTag, "initialize WiFi");

    wifi_config_t wifi_config = {};
    strlcpy(reinterpret_cast<char*>(wifi_config.ap.ssid), kApSsid,
            sizeof(wifi_config.ap.ssid));
    strlcpy(reinterpret_cast<char*>(wifi_config.ap.password), kApPassword,
            sizeof(wifi_config.ap.password));
    wifi_config.ap.ssid_len = strlen(kApSsid);
    wifi_config.ap.channel = 1;
    wifi_config.ap.max_connection = 4;
    wifi_config.ap.authmode = WIFI_AUTH_WPA2_PSK;

    ESP_RETURN_ON_ERROR(esp_wifi_set_mode(WIFI_MODE_AP), kLogTag, "set AP mode");
    ESP_RETURN_ON_ERROR(esp_wifi_set_config(WIFI_IF_AP, &wifi_config), kLogTag,
                        "configure AP");
    return esp_wifi_start();
}

esp_err_t WebController::StartHttpServer() {
    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.max_uri_handlers = 12;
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
    char json[256];
    snprintf(json, sizeof(json),
             "{\"currentCommand\":\"%s\",\"currentFace\":\"%s\","
             "\"networkConnected\":false,"
             "\"apIP\":\"192.168.4.1\",\"apSsid\":\"%s\"}",
             self->motion_.CurrentCommandName(), self->faces_.CurrentFaceName(), kApSsid);
    return SendJson(request, json);
}

esp_err_t WebController::ApiCommandHandler(httpd_req_t* request) {
    if (request->content_len <= 0 || request->content_len >= 512) {
        return SendJson(request, "{\"error\":\"请求内容长度无效\"}", "400 Bad Request");
    }
    char body[512];
    size_t received = 0;
    while (received < static_cast<size_t>(request->content_len)) {
        const int result = httpd_req_recv(request, body + received,
                                          request->content_len - received);
        if (result <= 0) return ESP_FAIL;
        received += result;
    }
    body[received] = '\0';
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
    if (has_command && self->SubmitNamed(command, has_face ? face : nullptr) != ESP_OK) {
        return SendJson(request, "{\"error\":\"命令无法识别\"}", "400 Bad Request");
    }
    if (!has_command && self->faces_.SetFace(face) != ESP_OK) {
        return SendJson(request, "{\"error\":\"显示器不可用\"}", "503 Service Unavailable");
    }
    return SendJson(request, "{\"status\":\"ok\"}");
}

esp_err_t WebController::WifiStatusHandler(httpd_req_t* request) {
    return SendJson(request,
        "{\"connected\":false,\"connecting\":false,\"apMode\":true,"
        "\"message\":\"外部 Wi-Fi 配网功能尚未迁移\"}");
}

esp_err_t WebController::WifiUnsupportedHandler(httpd_req_t* request) {
    return SendJson(request,
                    "{\"success\":false,\"error\":\"外部 Wi-Fi 配网功能尚未迁移\"}",
                    "501 Not Implemented");
}

}  // namespace sesame
