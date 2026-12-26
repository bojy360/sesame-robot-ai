#include "art_store.hpp"

#include <cstdio>
#include <cstring>
#include <unistd.h>

extern "C" {
#include "esp_log.h"
#include "esp_random.h"
#include "esp_rom_crc.h"
#include "esp_spiffs.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_art";
constexpr char kBasePath[] = "/spiffs";
constexpr char kArtPath[] = "/spiffs/art.bin";
constexpr char kTmpPath[] = "/spiffs/art.tmp";
constexpr size_t kHeaderSize = 16;
constexpr uint32_t kDefaultBgRgb = 0x2A2A2A;

uint32_t ReadU32Le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

bool SleepInterruptible(uint32_t ms, bool (*should_abort)(void*), void* context) {
    const TickType_t start = xTaskGetTickCount();
    const TickType_t total = pdMS_TO_TICKS(ms);
    while (xTaskGetTickCount() - start < total) {
        if (should_abort != nullptr && should_abort(context)) return false;
        const TickType_t elapsed = xTaskGetTickCount() - start;
        const TickType_t left = elapsed < total ? total - elapsed : 0;
        const TickType_t step = left < pdMS_TO_TICKS(40) ? left : pdMS_TO_TICKS(40);
        if (step > 0) vTaskDelay(step);
    }
    return should_abort == nullptr || !should_abort(context);
}

}  // namespace

esp_err_t ArtStore::Start() {
    if (!FaceController::SupportsColor()) {
        ESP_LOGI(kLogTag, "non-colour display; art store disabled");
        return ESP_OK;
    }
    esp_vfs_spiffs_conf_t config = {};
    config.base_path = kBasePath;
    config.partition_label = "storage";
    config.max_files = 4;
    config.format_if_mount_failed = true;
    const esp_err_t err = esp_vfs_spiffs_register(&config);
    if (err != ESP_OK) {
        ESP_LOGW(kLogTag, "SPIFFS mount failed: %s", esp_err_to_name(err));
        return err;
    }
    mounted_.store(true);

    std::lock_guard<std::mutex> lock(mutex_);
    if (LoadFromFile(kArtPath)) {
        count_.store(info_.count);
        ESP_LOGI(kLogTag, "loaded art pack v%lu (%u artworks, crc=0x%08lx)",
                 static_cast<unsigned long>(info_.version), info_.count,
                 static_cast<unsigned long>(info_.crc32));
    } else {
        info_ = {};
        count_.store(0);
        ESP_LOGI(kLogTag, "no art pack stored yet");
    }
    return ESP_OK;
}

ArtPackInfo ArtStore::info() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return info_;
}

bool ArtStore::ParseBuffer(const uint8_t* data, size_t total_size, ArtPackInfo* out_info,
                           std::array<uint32_t, kMaxPalette>* out_palette,
                           uint8_t* out_palette_count,
                           std::array<uint32_t, kMaxArtworks>* out_offsets) {
    if (data == nullptr || total_size < kHeaderSize + 10) return false;
    if (data[0] != 'S' || data[1] != 'A' || data[2] != 'R' || data[3] != 'T') return false;

    const uint32_t version = ReadU32Le(data + 4);
    const uint32_t expected_crc = ReadU32Le(data + 8);
    const uint8_t count = data[12];
    const uint8_t pal_count = data[13];
    if (count == 0 || pal_count == 0 || pal_count > kMaxPalette) return false;

    const size_t body_bytes = total_size - kHeaderSize;
    const uint32_t crc = esp_rom_crc32_le(0, data + kHeaderSize, body_bytes);
    if (crc != expected_crc) {
        ESP_LOGW(kLogTag, "art pack CRC mismatch: got 0x%08lx expected 0x%08lx",
                 static_cast<unsigned long>(crc), static_cast<unsigned long>(expected_crc));
        return false;
    }

    const size_t pal_bytes = static_cast<size_t>(pal_count) * 3;
    const size_t table_bytes = static_cast<size_t>(count) * 4;
    if (body_bytes < pal_bytes + table_bytes) return false;

    const uint8_t* pal_ptr = data + kHeaderSize;
    for (uint8_t i = 0; i < pal_count; ++i) {
        (*out_palette)[i] = (static_cast<uint32_t>(pal_ptr[i * 3]) << 16) |
                            (static_cast<uint32_t>(pal_ptr[i * 3 + 1]) << 8) |
                            static_cast<uint32_t>(pal_ptr[i * 3 + 2]);
    }
    const uint8_t* table_ptr = pal_ptr + pal_bytes;
    const uint32_t data_start = static_cast<uint32_t>(kHeaderSize + pal_bytes + table_bytes);
    for (uint8_t i = 0; i < count; ++i) {
        const uint32_t off = ReadU32Le(table_ptr + i * 4);
        if (off < data_start || off >= total_size) return false;
        (*out_offsets)[i] = off;
    }

    out_info->version = version;
    out_info->crc32 = expected_crc;
    out_info->count = count;
    *out_palette_count = pal_count;
    return true;
}

bool ArtStore::LoadFromFile(const char* path) {
    FILE* f = fopen(path, "rb");
    if (f == nullptr) return false;
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        return false;
    }
    const long len = ftell(f);
    if (len < static_cast<long>(kHeaderSize + 10) || len > static_cast<long>(kMaxPackBytes)) {
        fclose(f);
        return false;
    }
    if (fseek(f, 0, SEEK_SET) != 0) {
        fclose(f);
        return false;
    }
    std::vector<uint8_t> raw(static_cast<size_t>(len));
    const size_t read_n = fread(raw.data(), 1, raw.size(), f);
    fclose(f);
    if (read_n != raw.size()) return false;

    ArtPackInfo next_info{};
    uint8_t next_pal_count = 0;
    if (!ParseBuffer(raw.data(), raw.size(), &next_info, &scratch_palette_, &next_pal_count,
                     &scratch_offsets_)) {
        return false;
    }
    info_ = next_info;
    palette_ = scratch_palette_;
    palette_count_ = next_pal_count;
    offsets_ = scratch_offsets_;
    return true;
}

esp_err_t ArtStore::BeginWrite(uint32_t total_size, uint32_t expected_crc32) {
    if (!mounted_.load()) return ESP_ERR_NOT_SUPPORTED;
    if (total_size < kHeaderSize + 10 || total_size > kMaxPackBytes) {
        return ESP_ERR_INVALID_ARG;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    upload_buf_.clear();
    upload_buf_.resize(total_size);
    upload_expected_size_ = total_size;
    upload_expected_crc_ = expected_crc32;
    upload_written_ = 0;
    uploading_ = true;
    return ESP_OK;
}

esp_err_t ArtStore::WriteChunk(uint32_t offset, const uint8_t* data, size_t length) {
    if (!mounted_.load()) return ESP_ERR_NOT_SUPPORTED;
    std::lock_guard<std::mutex> lock(mutex_);
    if (!uploading_) return ESP_ERR_INVALID_STATE;
    if (data == nullptr || length == 0 || offset != upload_written_ ||
        offset + length > upload_expected_size_) {
        return ESP_ERR_INVALID_ARG;
    }
    memcpy(upload_buf_.data() + offset, data, length);
    upload_written_ += static_cast<uint32_t>(length);
    return ESP_OK;
}

esp_err_t ArtStore::Commit() {
    if (!mounted_.load()) return ESP_ERR_NOT_SUPPORTED;
    std::lock_guard<std::mutex> lock(mutex_);
    if (!uploading_) return ESP_ERR_INVALID_STATE;
    uploading_ = false;

    if (upload_written_ != upload_expected_size_) {
        upload_buf_.clear();
        upload_buf_.shrink_to_fit();
        return ESP_ERR_INVALID_SIZE;
    }

    ArtPackInfo next_info{};
    uint8_t next_pal_count = 0;
    if (!ParseBuffer(upload_buf_.data(), upload_buf_.size(), &next_info, &scratch_palette_,
                     &next_pal_count, &scratch_offsets_) ||
        next_info.crc32 != upload_expected_crc_) {
        upload_buf_.clear();
        upload_buf_.shrink_to_fit();
        return ESP_ERR_INVALID_CRC;
    }

    // Write the validated pack in one shot to SPIFFS and atomically swap.
    unlink(kTmpPath);
    FILE* f = fopen(kTmpPath, "wb");
    if (f == nullptr) {
        upload_buf_.clear();
        upload_buf_.shrink_to_fit();
        return ESP_FAIL;
    }
    const size_t wrote = fwrite(upload_buf_.data(), 1, upload_buf_.size(), f);
    fclose(f);
    upload_buf_.clear();
    upload_buf_.shrink_to_fit();
    if (wrote != upload_expected_size_) {
        unlink(kTmpPath);
        return ESP_FAIL;
    }

    unlink(kArtPath);
    if (rename(kTmpPath, kArtPath) != 0) {
        unlink(kTmpPath);
        return ESP_FAIL;
    }
    info_ = next_info;
    palette_ = scratch_palette_;
    palette_count_ = next_pal_count;
    offsets_ = scratch_offsets_;
    count_.store(info_.count);
    ESP_LOGI(kLogTag, "saved art pack v%lu (%u artworks, %lu bytes)",
             static_cast<unsigned long>(info_.version), info_.count,
             static_cast<unsigned long>(upload_expected_size_));
    return ESP_OK;
}

void ArtStore::AbortWrite() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (uploading_) {
        uploading_ = false;
        upload_buf_.clear();
        upload_buf_.shrink_to_fit();
    }
}

bool ArtStore::PlayRandom(FaceController& faces, uint8_t* last_index,
                          bool (*should_abort)(void*), void* context) {
    if (!mounted_.load() || !faces.ready()) return false;

    size_t art_len = 0;
    uint8_t pal_count = 0;
    uint8_t bg_idx = 0xFF;
    uint8_t stroke_count = 0;
    uint32_t bg_rgb = kDefaultBgRgb;
    std::array<uint32_t, kMaxPalette> local_palette{};
    std::vector<uint8_t> art_copy;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (info_.count == 0) return false;
        uint8_t idx = static_cast<uint8_t>(esp_random() % info_.count);
        if (info_.count > 1 && last_index != nullptr && idx == *last_index) {
            idx = static_cast<uint8_t>((idx + 1) % info_.count);
        }
        if (last_index != nullptr) *last_index = idx;

        FILE* f = fopen(kArtPath, "rb");
        if (f == nullptr) return false;
        if (fseek(f, static_cast<long>(offsets_[idx]), SEEK_SET) != 0) {
            fclose(f);
            return false;
        }
        art_len = fread(play_buf_.data(), 1, play_buf_.size(), f);
        fclose(f);
        if (art_len < 2) return false;
        art_copy.assign(play_buf_.data(), play_buf_.data() + art_len);
        local_palette = palette_;
        pal_count = palette_count_;
    }

    bg_idx = art_copy[0];
    stroke_count = art_copy[1];
    bg_rgb = bg_idx < pal_count ? local_palette[bg_idx] : kDefaultBgRgb;
    if (faces.ClearCanvas(bg_rgb) != ESP_OK) return false;

    size_t cursor = 2;
    for (uint8_t s = 0; s < stroke_count; ++s) {
        if (cursor + 2 > art_copy.size()) break;
        const uint8_t color_idx = art_copy[cursor++];
        const uint8_t cell_count = art_copy[cursor++];
        if (cursor + cell_count > art_copy.size()) break;
        const uint32_t rgb = color_idx < pal_count ? local_palette[color_idx] : 0xFFFFFF;
        for (uint8_t c = 0; c < cell_count; ++c) {
            if (should_abort != nullptr && should_abort(context)) return false;
            const uint8_t cell = art_copy[cursor + c];
            faces.PaintCanvas(rgb, &cell, 1);
            if (!SleepInterruptible(35, should_abort, context)) return false;
        }
        cursor += cell_count;
    }

    // Hold the finished artwork for 6 seconds so kids can admire it.
    if (!SleepInterruptible(6000, should_abort, context)) return false;
    faces.CloseCanvas();
    return true;
}

}  // namespace sesame
