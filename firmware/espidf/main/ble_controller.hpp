#pragma once

#include <cstddef>
#include <cstdint>

#include "face_controller.hpp"
#include "motion_controller.hpp"

extern "C" {
#include "esp_err.h"
}

namespace sesame {

// BLE GATT peripheral implementing Sesame BLE protocol v1 (docs/ble-protocol.md).
// Requests are JSON objects written to the command characteristic; each
// request is answered by a JSON notification on the event characteristic.
class BleController {
public:
    static constexpr uint8_t kProtocolVersion = 1;

    BleController(MotionController& motion, FaceController& faces)
        : motion_(motion), faces_(faces) {}

    esp_err_t Start();

    // Protocol handlers; called from the NimBLE host task.
    void HandleRequest(const char* request, char* response, size_t response_size);
    void BuildStatus(char* output, size_t output_size) const;
    void BuildInfo(char* output, size_t output_size) const;
    void StopMotion();

private:
    MotionController& motion_;
    FaceController& faces_;
};

}  // namespace sesame
