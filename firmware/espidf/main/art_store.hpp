#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

#include "face_controller.hpp"

extern "C" {
#include "esp_err.h"
}

namespace sesame {

struct ArtPackInfo {
    uint32_t version = 0;
    uint32_t crc32 = 0;
    uint8_t count = 0;
};

// Stores the App-synced 16x16 colour pixel art pack (`SART` v1) in the
// SPIFFS `storage` partition and replays artworks stroke-by-stroke on the
// 240x240 TFT during autonomous roam mode.
//
// Large buffers live as members (global .bss) or on the heap so BLE callbacks
// running on the 4 KB NimBLE host stack never overflow.
class ArtStore {
public:
    static constexpr size_t kMaxPackBytes = 64 * 1024;
    static constexpr size_t kMaxArtworks = 255;
    static constexpr size_t kMaxPalette = 32;

    esp_err_t Start();

    ArtPackInfo info() const;
    uint8_t count() const { return count_.load(); }
    bool ready() const { return mounted_.load(); }

    // Buffered atomic BLE upload: accumulates chunks in RAM (~15 KB), validates
    // header + CRC32, then writes /spiffs/art.tmp and atomically renames to
    // /spiffs/art.bin on Commit().
    esp_err_t BeginWrite(uint32_t total_size, uint32_t expected_crc32);
    esp_err_t WriteChunk(uint32_t offset, const uint8_t* data, size_t length);
    esp_err_t Commit();
    void AbortWrite();

    // Picks a random artwork (avoiding `*last_index`), draws it pixel-by-pixel
    // on `faces`, pauses to show the finished picture, then closes the canvas.
    // Returns false if aborted early or no artwork is available.
    bool PlayRandom(FaceController& faces, uint8_t* last_index,
                    bool (*should_abort)(void*), void* context);

private:
    bool ParseBuffer(const uint8_t* data, size_t total_size, ArtPackInfo* out_info,
                     std::array<uint32_t, kMaxPalette>* out_palette, uint8_t* out_palette_count,
                     std::array<uint32_t, kMaxArtworks>* out_offsets);
    bool LoadFromFile(const char* path);

    mutable std::mutex mutex_;
    std::atomic<bool> mounted_{false};
    std::atomic<uint8_t> count_{0};
    ArtPackInfo info_{};
    std::array<uint32_t, kMaxPalette> palette_{};
    uint8_t palette_count_ = 0;
    std::array<uint32_t, kMaxArtworks> offsets_{};

    // Scratch buffers kept off the task stack (guarded by mutex_).
    std::array<uint32_t, kMaxPalette> scratch_palette_{};
    std::array<uint32_t, kMaxArtworks> scratch_offsets_{};
    std::array<uint8_t, 768> play_buf_{};

    // Active upload state (guarded by mutex_).
    std::vector<uint8_t> upload_buf_;
    uint32_t upload_expected_size_ = 0;
    uint32_t upload_expected_crc_ = 0;
    uint32_t upload_written_ = 0;
    bool uploading_ = false;
};

}  // namespace sesame
