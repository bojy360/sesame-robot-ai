#pragma once

#include <cstddef>
#include <cstdint>
#include <mutex>

extern "C" {
#include "esp_err.h"
#include "esp_ota_ops.h"
}

namespace sesame {

// Receives a firmware image over the dedicated BLE binary OTA characteristic,
// writes it to the inactive OTA partition, verifies CRC32, and schedules a
// reboot. Supports rollback via ESP-IDF bootloader when the new image fails.
class OtaUpdater {
public:
    static constexpr size_t kMaxImageBytes = 0x1D0000;  // 1856 KB slot

    bool supported() const;
    bool active() const;
    uint32_t written() const;

    esp_err_t Begin(uint32_t total_size, uint32_t expected_crc32);
    // Binary packet format: [offset:u32 LE][payload bytes...].
    // Out-of-order packets are ignored; the App reconciles with `ota.sync`.
    void WritePacket(const uint8_t* packet, size_t length);
    esp_err_t Commit();
    void Abort();

private:
    mutable std::mutex mutex_;
    const esp_partition_t* partition_ = nullptr;
    esp_ota_handle_t handle_ = 0;
    bool active_ = false;
    uint32_t expected_size_ = 0;
    uint32_t expected_crc_ = 0;
    uint32_t written_ = 0;
    uint32_t running_crc_ = 0;
};

}  // namespace sesame
