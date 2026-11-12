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

// Two-servo camera gimbal on its own PCA9685 channels (see Kconfig
// "Camera gimbal"). It is not a leg joint: motions, `off` and the joints
// event leave it alone.
enum class GimbalAxis : uint8_t {
    Pan = 0,   // Base, turns left/right.
    Tilt,      // Camera, looks up/down.
    Count,
};

constexpr size_t kGimbalAxisCount = static_cast<size_t>(GimbalAxis::Count);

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
    // Sets a gimbal axis to `angle` at once (clamped to its Kconfig limits);
    // fractional angles use the PCA9685's full resolution. GimbalController
    // drives this for smooth motion.
    esp_err_t SetGimbal(GimbalAxis axis, float angle);
    esp_err_t DisableGimbal();
    static void GimbalLimits(GimbalAxis axis, float* min_angle, float* max_angle);
    // Last commanded gimbal angle, or -1 while the output is off.
    int GimbalAngle(GimbalAxis axis) const;
    // Verifies the I2C link and each channel's registers. SG90 servos give no
    // feedback, so this cannot tell whether a servo is physically attached.
    ServoSelfTestResult SelfTest();
    bool ready() const { return ready_; }
    // The shared I2C bus (GPIO8/9), also used by the BQ25798 charger; null
    // until Initialize() has created it.
    i2c_master_bus_handle_t bus() const { return i2c_bus_; }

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
    std::array<int, kGimbalAxisCount> gimbal_angle_{{-1, -1}};
    bool ready_ = false;
};

}  // namespace sesame
