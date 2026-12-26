#include "ota_updater.hpp"

extern "C" {
#include "esp_log.h"
#include "esp_rom_crc.h"
#include "esp_system.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_ota";

uint32_t ReadU32Le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

void RebootTask(void*) {
    vTaskDelay(pdMS_TO_TICKS(500));
    esp_restart();
}

}  // namespace

bool OtaUpdater::supported() const {
    return esp_ota_get_next_update_partition(nullptr) != nullptr;
}

bool OtaUpdater::active() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return active_;
}

uint32_t OtaUpdater::written() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return written_;
}

esp_err_t OtaUpdater::Begin(uint32_t total_size, uint32_t expected_crc32) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (active_) {
        esp_ota_abort(handle_);
        handle_ = 0;
        active_ = false;
    }
    partition_ = esp_ota_get_next_update_partition(nullptr);
    if (partition_ == nullptr) return ESP_ERR_NOT_SUPPORTED;
    if (total_size < 65536 || total_size > partition_->size) {
        return ESP_ERR_INVALID_SIZE;
    }
    const esp_err_t err = esp_ota_begin(partition_, total_size, &handle_);
    if (err != ESP_OK) {
        ESP_LOGE(kLogTag, "esp_ota_begin failed: %s", esp_err_to_name(err));
        return err;
    }
    active_ = true;
    expected_size_ = total_size;
    expected_crc_ = expected_crc32;
    written_ = 0;
    running_crc_ = 0;
    ESP_LOGI(kLogTag, "OTA started -> %s (%lu bytes, crc=0x%08lx)", partition_->label,
             static_cast<unsigned long>(total_size), static_cast<unsigned long>(expected_crc32));
    return ESP_OK;
}

void OtaUpdater::WritePacket(const uint8_t* packet, size_t length) {
    if (packet == nullptr || length <= 4) return;
    std::lock_guard<std::mutex> lock(mutex_);
    if (!active_) return;
    const uint32_t offset = ReadU32Le(packet);
    const uint8_t* payload = packet + 4;
    const size_t payload_len = length - 4;
    // Sequential writes only; if a BLE packet was dropped, ignore subsequent
    // out-of-order packets until the App queries `ota.sync` and resumes from
    // `written_`.
    if (offset != written_ || offset + payload_len > expected_size_) return;
    const esp_err_t err = esp_ota_write(handle_, payload, payload_len);
    if (err != ESP_OK) {
        ESP_LOGE(kLogTag, "esp_ota_write failed at %lu: %s",
                 static_cast<unsigned long>(offset), esp_err_to_name(err));
        esp_ota_abort(handle_);
        handle_ = 0;
        active_ = false;
        return;
    }
    running_crc_ = esp_rom_crc32_le(running_crc_, payload, payload_len);
    written_ += static_cast<uint32_t>(payload_len);
}

esp_err_t OtaUpdater::Commit() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!active_) return ESP_ERR_INVALID_STATE;
    active_ = false;

    if (written_ != expected_size_) {
        ESP_LOGE(kLogTag, "OTA size mismatch: got %lu expected %lu",
                 static_cast<unsigned long>(written_),
                 static_cast<unsigned long>(expected_size_));
        esp_ota_abort(handle_);
        handle_ = 0;
        return ESP_ERR_INVALID_SIZE;
    }
    if (running_crc_ != expected_crc_) {
        ESP_LOGE(kLogTag, "OTA CRC mismatch: got 0x%08lx expected 0x%08lx",
                 static_cast<unsigned long>(running_crc_),
                 static_cast<unsigned long>(expected_crc_));
        esp_ota_abort(handle_);
        handle_ = 0;
        return ESP_ERR_INVALID_CRC;
    }

    esp_err_t err = esp_ota_end(handle_);
    handle_ = 0;
    if (err != ESP_OK) {
        ESP_LOGE(kLogTag, "esp_ota_end failed: %s", esp_err_to_name(err));
        return err;
    }
    err = esp_ota_set_boot_partition(partition_);
    if (err != ESP_OK) {
        ESP_LOGE(kLogTag, "esp_ota_set_boot_partition failed: %s", esp_err_to_name(err));
        return err;
    }
    ESP_LOGI(kLogTag, "OTA committed -> %s; rebooting shortly", partition_->label);
    xTaskCreate(RebootTask, "sesame_reboot", 2048, nullptr, 5, nullptr);
    return ESP_OK;
}

void OtaUpdater::Abort() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!active_) return;
    ESP_LOGW(kLogTag, "OTA aborted at %lu/%lu bytes", static_cast<unsigned long>(written_),
             static_cast<unsigned long>(expected_size_));
    esp_ota_abort(handle_);
    handle_ = 0;
    active_ = false;
    written_ = 0;
}

}  // namespace sesame
