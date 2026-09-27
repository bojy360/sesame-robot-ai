#pragma once

#include <array>
#include <cstdint>

extern "C" {
#include "driver/i2c_master.h"
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
}

namespace sesame {

enum class Joint : uint8_t {
    R1 = 0,
    R2,
    L1,
    L2,
    R4,
    R3,
    L3,
    L4,
    Count,
};

constexpr size_t kJointCount = static_cast<size_t>(Joint::Count);

const char* JointName(Joint joint);
bool ParseJoint(const char* text, Joint* joint);

struct ServoSelfTestResult {
    // PCA9685 answers on I2C and still holds the configured 50 Hz prescale.
    bool driver_ok = false;
    // Bit n set: Joint n's PWM registers read back as last written.
    uint8_t channel_ok_mask = 0;
};

struct ServoCalibration {
    int16_t trim_degrees = 0;
    uint8_t min_angle = 0;
    uint8_t max_angle = 180;
    bool reversed = false;
};

class ServoController {
public:
    ServoController() = default;
    ~ServoController() = default;

    esp_err_t Initialize();
    esp_err_t SetAngle(Joint joint, int logical_angle);
    esp_err_t Disable(Joint joint);
    esp_err_t DisableAll();
    esp_err_t SetCalibration(Joint joint, const ServoCalibration& calibration);
    ServoCalibration GetCalibration(Joint joint) const;
    int LastLogicalAngle(Joint joint) const;
    // Verifies the I2C link and each channel's registers. SG90 servos give no
    // feedback, so this cannot tell whether a servo is physically attached.
    ServoSelfTestResult SelfTest();
    bool ready() const { return ready_; }

private:
    esp_err_t WriteRegister(uint8_t reg, const uint8_t* data, size_t length);
    esp_err_t ReadRegister(uint8_t reg, uint8_t* data, size_t length);
    esp_err_t WriteChannel(Joint joint, const uint8_t (&values)[4]);
    esp_err_t SetChannelTicks(Joint joint, uint16_t ticks);
    bool IsValidJoint(Joint joint) const;

    i2c_master_bus_handle_t i2c_bus_ = nullptr;
    i2c_master_dev_handle_t pca9685_ = nullptr;
    mutable SemaphoreHandle_t mutex_ = nullptr;
    std::array<ServoCalibration, kJointCount> calibration_{};
    std::array<int, kJointCount> last_logical_angle_{{-1, -1, -1, -1, -1, -1, -1, -1}};
    // Indexed by Joint, not by PCA9685 channel.
    std::array<std::array<uint8_t, 4>, kJointCount> channel_registers_{};
    bool ready_ = false;
};

}  // namespace sesame
