#include "ota_updater.hpp"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>

extern "C" {
#include "esp_app_desc.h"
#include "esp_app_format.h"
#include "esp_log.h"
#include "esp_ota_ops.h"
#include "esp_system.h"
#include "esp_timer.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_cam_ota";
constexpr int64_t kGrantLifetimeUs = 120 * 1000 * 1000;
constexpr size_t kChunk = 4096;
// The image header, the first segment header and the app description lead
// every application image.
constexpr size_t kDescriptionEnd =
    sizeof(esp_image_header_t) + sizeof(esp_image_segment_header_t) + sizeof(esp_app_desc_t);
constexpr int kMaxReceiveTimeouts = 5;

esp_err_t Reply(httpd_req_t* request, const char* status, const char* json) {
    httpd_resp_set_status(request, status);
    httpd_resp_set_type(request, "application/json");
    return httpd_resp_sendstr(request, json);
}

esp_err_t Fail(httpd_req_t* request, const char* status, const char* message) {
    char json[96];
    snprintf(json, sizeof(json), "{\"error\":\"%s\"}", message);
    ESP_LOGW(kLogTag, "update rejected: %s", message);
    return Reply(request, status, json);
}

// Null if `data` is an application image for this chip and project.
const char* CheckImage(const uint8_t* data, const esp_app_desc_t** description) {
    const auto* header = reinterpret_cast<const esp_image_header_t*>(data);
    *description = reinterpret_cast<const esp_app_desc_t*>(
        data + sizeof(esp_image_header_t) + sizeof(esp_image_segment_header_t));
    if (header->magic != ESP_IMAGE_HEADER_MAGIC ||
        (*description)->magic_word != ESP_APP_DESC_MAGIC_WORD) {
        return "不是固件文件";
    }
    if (header->chip_id != CONFIG_IDF_FIRMWARE_CHIP_ID) return "芯片型号不符";
    if (strncmp((*description)->project_name, esp_app_get_description()->project_name,
                sizeof((*description)->project_name)) != 0) {
        return "不是摄像头模块固件";
    }
    return nullptr;
}

void Restart(void*) { esp_restart(); }

}  // namespace

void OtaUpdater::Grant(const uint8_t token[camlink::kOtaTokenLength]) {
    std::lock_guard<std::mutex> lock(mutex_);
    memcpy(token_, token, sizeof(token_));
    expires_us_ = esp_timer_get_time() + kGrantLifetimeUs;
    ESP_LOGI(kLogTag, "robot allowed one firmware update");
}

bool OtaUpdater::TakeToken(const char* hex) {
    if (strlen(hex) != camlink::kOtaTokenLength * 2) return false;
    uint8_t token[camlink::kOtaTokenLength];
    for (size_t i = 0; i < sizeof(token); ++i) {
        char byte[3] = {hex[2 * i], hex[2 * i + 1], '\0'};
        char* end = nullptr;
        token[i] = static_cast<uint8_t>(strtoul(byte, &end, 16));
        if (end != byte + 2) return false;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    if (esp_timer_get_time() >= expires_us_) return false;
    uint8_t difference = 0;
    for (size_t i = 0; i < sizeof(token); ++i) difference |= token[i] ^ token_[i];
    if (difference != 0) return false;
    expires_us_ = 0;  // one upload per grant
    memset(token_, 0, sizeof(token_));
    return true;
}

esp_err_t OtaUpdater::HandleUpload(httpd_req_t* request) {
    char token[camlink::kOtaTokenLength * 2 + 1] = {};
    if (httpd_req_get_hdr_value_str(request, "X-Ota-Token", token, sizeof(token)) != ESP_OK ||
        !TakeToken(token)) {
        return Fail(request, "403 Forbidden", "未授权");
    }
    if (busy_.exchange(true)) return Fail(request, "409 Conflict", "正在升级");

    const esp_partition_t* slot = esp_ota_get_next_update_partition(nullptr);
    const size_t total = request->content_len;
    const char* error = nullptr;
    const char* status = "400 Bad Request";
    std::unique_ptr<uint8_t, decltype(&free)> buffer(static_cast<uint8_t*>(malloc(kChunk)),
                                                     &free);
    esp_ota_handle_t handle = 0;
    bool begun = false;
    size_t received = 0;
    int timeouts = 0;
    const esp_app_desc_t* description = nullptr;
    char version[sizeof(description->version)] = {};

    if (slot == nullptr) {
        error = "没有升级分区";
        status = "500 Internal Server Error";
    } else if (buffer == nullptr) {
        error = "内存不足";
        status = "500 Internal Server Error";
    } else if (total < kDescriptionEnd || total > slot->size) {
        error = "文件大小不对";
    }
    ESP_LOGI(kLogTag, "receiving %u bytes for %s", static_cast<unsigned>(total),
             slot != nullptr ? slot->label : "-");
    while (error == nullptr && received < total) {
        // The first chunk is filled completely so the image can be checked.
        size_t filled = 0;
        const size_t want = std::min(kChunk, total - received);
        while (filled < want) {
            const int got = httpd_req_recv(request, reinterpret_cast<char*>(buffer.get()) + filled,
                                           want - filled);
            if (got == HTTPD_SOCK_ERR_TIMEOUT && ++timeouts <= kMaxReceiveTimeouts) continue;
            if (got <= 0) {
                error = "传输中断";
                break;
            }
            filled += got;
            timeouts = 0;
            if (received > 0) break;
        }
        if (error != nullptr) break;
        if (received == 0) {
            error = CheckImage(buffer.get(), &description);
            if (error != nullptr) break;
            strlcpy(version, description->version, sizeof(version));
            // The sensor's DMA, its interrupts and the stream compete with
            // the flash writes, which stall both cores; the module restarts
            // after the update anyway.
            camera_.Stop();
            if (esp_ota_begin(slot, OTA_WITH_SEQUENTIAL_WRITES, &handle) != ESP_OK) {
                error = "无法开始写入";
                status = "500 Internal Server Error";
                break;
            }
            begun = true;
        }
        if (esp_ota_write(handle, buffer.get(), filled) != ESP_OK) {
            error = "写入失败";
            status = "500 Internal Server Error";
            break;
        }
        received += filled;
    }
    if (error == nullptr) {
        begun = false;
        // Verifies the image's checksum and SHA-256.
        if (esp_ota_end(handle) != ESP_OK) {
            error = "固件校验失败";
        } else if (esp_ota_set_boot_partition(slot) != ESP_OK) {
            error = "无法切换分区";
            status = "500 Internal Server Error";
        }
    }
    if (begun) esp_ota_abort(handle);
    if (error != nullptr) {
        busy_ = false;
        if (!camera_.ready() && camera_.Initialize() != ESP_OK) {
            ESP_LOGE(kLogTag, "camera did not restart after the failed update");
        }
        return Fail(request, status, error);
    }

    ESP_LOGI(kLogTag, "firmware %s written to %s; restarting", version, slot->label);
    char json[80];
    snprintf(json, sizeof(json), "{\"ok\":true,\"version\":\"%s\"}", version);
    Reply(request, "200 OK", json);
    // Restart once the response has left.
    const esp_timer_create_args_t restart = {
        .callback = Restart, .arg = nullptr, .dispatch_method = ESP_TIMER_TASK,
        .name = "ota_restart", .skip_unhandled_events = false};
    esp_timer_handle_t timer = nullptr;
    if (esp_timer_create(&restart, &timer) != ESP_OK ||
        esp_timer_start_once(timer, 1000 * 1000) != ESP_OK) {
        esp_restart();
    }
    return ESP_OK;
}

void OtaUpdater::ConfirmRunningImage() {
    esp_ota_img_states_t state;
    if (esp_ota_get_state_partition(esp_ota_get_running_partition(), &state) == ESP_OK &&
        state == ESP_OTA_IMG_PENDING_VERIFY) {
        esp_ota_mark_app_valid_cancel_rollback();
        ESP_LOGI(kLogTag, "updated firmware confirmed");
    }
}

}  // namespace sesame
