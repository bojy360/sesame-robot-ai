#pragma once

#include <atomic>
#include <cstdint>

namespace sesame {

// Counters since boot for GET /status, so a slow or broken stream can be
// traced without a serial cable: is the stream restarting, is Wi-Fi
// dropping, or is the robot link coming and going?
struct Diagnostics {
    std::atomic<bool> streaming{false};
    std::atomic<uint32_t> stream_sessions{0};
    std::atomic<bool> robot_linked{false};
    std::atomic<uint32_t> robot_link_losses{0};
    std::atomic<uint32_t> wifi_drops{0};
    std::atomic<uint16_t> last_drop_reason{0};
    // Times the module left its network to search for the robot (at boot
    // only, so at most one per boot).
    std::atomic<uint32_t> wifi_suspends{0};
    // Times the module moved to a stronger access point of its network.
    std::atomic<uint32_t> roams{0};
};

extern Diagnostics g_diagnostics;

}  // namespace sesame
