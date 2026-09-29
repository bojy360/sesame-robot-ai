#include "servo_controller.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

extern "C" {
#include "esp_check.h"
#include "sdkconfig.h"
#include "esp_log.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_servo";
constexpr gpio_num_t kI2cSda = GPIO_NUM_8;
constexpr gpio_num_t kI2cScl = GPIO_NUM_9;
constexpr uint8_t kPca9685Address = 0x40;
constexpr uint32_t kI2cFrequencyHz = 400000;
constexpr int kI2cWriteAttempts = 3;
// Logical 0-180 degrees map linearly onto this pulse range; see the
// "Sesame robot" menu in Kconfig.projbuild (default: SG90, 500-2500 us).
constexpr uint16_t kServoMinUs = CONFIG_SESAME_SERVO_MIN_US;
constexpr uint16_t kServoMaxUs = CONFIG_SESAME_SERVO_MAX_US;
static_assert(kServoMinUs < kServoMaxUs, "servo pulse range is empty");
constexpr uint8_t kPcaMode1 = 0x00;
constexpr uint8_t kPcaPrescale = 0xfe;
constexpr uint8_t kPcaLed0OnLow = 0x06;
// 25 MHz oscillator, 4096 ticks and 50 Hz output gives prescale 121.
constexpr uint8_t kPcaPrescale50Hz = 121;

constexpr std::array<const char*, kJointCount> kJointNames = {
    "R1", "R2", "L1", "L2", "R4", "R3", "L3", "L4",
};
// Servos plug into every other PCA9685 header (CH0, CH2, ... CH14) so the
// connectors are not packed side by side; indexed by Joint.
constexpr std::array<uint8_t, kJointCount> kPcaChannels = {0, 2, 4, 6, 8, 10, 12, 14};
static_assert(kPcaChannels.back() < 16, "PCA9685 has 16 channels");

// Camera gimbal on two odd channels left free by the legs; indexed by
// GimbalAxis. See the "Camera gimbal" Kconfig menu.
struct GimbalAxisConfig {
    uint8_t channel;
    int min_angle;
    int max_angle;
    bool reversed;
};
#ifdef CONFIG_SESAME_GIMBAL_PAN_REVERSED
constexpr bool kGimbalPanReversed = true;
#else
constexpr bool kGimbalPanReversed = false;
#endif
#ifdef CONFIG_SESAME_GIMBAL_TILT_REVERSED
constexpr bool kGimbalTiltReversed = true;
#else
constexpr bool kGimbalTiltReversed = false;
#endif
constexpr std::array<GimbalAxisConfig, kGimbalAxisCount> kGimbalAxes = {{
    {CONFIG_SESAME_GIMBAL_PAN_CHANNEL, CONFIG_SESAME_GIMBAL_PAN_MIN,
     CONFIG_SESAME_GIMBAL_PAN_MAX, kGimbalPanReversed},
    {CONFIG_SESAME_GIMBAL_TILT_CHANNEL, CONFIG_SESAME_GIMBAL_TILT_MIN,
     CONFIG_SESAME_GIMBAL_TILT_MAX, kGimbalTiltReversed},
}};
constexpr int kGimbalCenter = 90;

constexpr bool UsesLegChannel(uint8_t channel) {
    for (const uint8_t leg : kPcaChannels) {
        if (leg == channel) return true;
    }
    return false;
}
static_assert(!UsesLegChannel(CONFIG_SESAME_GIMBAL_PAN_CHANNEL) &&
                  !UsesLegChannel(CONFIG_SESAME_GIMBAL_TILT_CHANNEL) &&
                  CONFIG_SESAME_GIMBAL_PAN_CHANNEL != CONFIG_SESAME_GIMBAL_TILT_CHANNEL,
              "gimbal channels must be distinct and not used by a leg");
static_assert(CONFIG_SESAME_GIMBAL_PAN_MIN <= kGimbalCenter &&
                  kGimbalCenter <= CONFIG_SESAME_GIMBAL_PAN_MAX &&
                  CONFIG_SESAME_GIMBAL_TILT_MIN <= kGimbalCenter &&
                  kGimbalCenter <= CONFIG_SESAME_GIMBAL_TILT_MAX,
              "gimbal limits must include the 90 degree center");

// PCA9685 ticks (4096 per 20 ms period) for a physical angle of 0-180.
uint16_t AngleToTicks(int physical_angle) {
    const uint32_t pulse_us = kServoMinUs +
        (static_cast<uint32_t>(kServoMaxUs - kServoMinUs) * physical_angle) / 180;
    return static_cast<uint16_t>((pulse_us * 4096) / 20000);
}

class MutexLock {
public:
    explicit MutexLock(SemaphoreHandle_t mutex) : mutex_(mutex) {
        locked_ = mutex_ != nullptr && xSemaphoreTake(mutex_, portMAX_DELAY) == pdTRUE;
    }
    ~MutexLock() {
        if (locked_) xSemaphoreGive(mutex_);
    }
    bool locked() const { return locked_; }

private:
    SemaphoreHandle_t mutex_;
    bool locked_ = false;
};

}  // namespace

const char* JointName(Joint joint) {
    const size_t index = static_cast<size_t>(joint);
    return index < kJointNames.size() ? kJointNames[index] : "?";
}

bool ParseJoint(const char* text, Joint* joint) {
    if (text == nullptr || joint == nullptr) return false;
    for (size_t i = 0; i < kJointNames.size(); ++i) {
        if (strcasecmp(text, kJointNames[i]) == 0) {
            *joint = static_cast<Joint>(i);
            return true;
        }
    }
    char* end = nullptr;
    const long index = strtol(text, &end, 10);
    if (end != text && *end == '\0' && index >= 0 && index < static_cast<long>(kJointCount)) {
        *joint = static_cast<Joint>(index);
        return true;
    }
    return false;
}

bool ServoController::IsValidJoint(Joint joint) const {
    return static_cast<size_t>(joint) < kJointCount;
}

esp_err_t ServoController::WriteRegister(uint8_t reg, const uint8_t* data, size_t length) {
    if (pca9685_ == nullptr || data == nullptr || length > 4) return ESP_ERR_INVALID_ARG;
    uint8_t buffer[5] = {reg, 0, 0, 0, 0};
    memcpy(buffer + 1, data, length);
    // Servo current spikes can glitch the bus while legs move; one lost
    // write would leave a pose half done, so reset the bus and try again.
    esp_err_t error = ESP_FAIL;
    for (int attempt = 1; attempt <= kI2cWriteAttempts; ++attempt) {
        error = i2c_master_transmit(pca9685_, buffer, length + 1, 100);
        if (error == ESP_OK) return ESP_OK;
        ESP_LOGW(kLogTag, "PCA9685 write 0x%02x failed (attempt %d/%d): %s", reg, attempt,
                 kI2cWriteAttempts, esp_err_to_name(error));
        if (i2c_bus_ != nullptr) i2c_master_bus_reset(i2c_bus_);
    }
    return error;
}

esp_err_t ServoController::ReadRegister(uint8_t reg, uint8_t* data, size_t length) {
    if (pca9685_ == nullptr || data == nullptr) return ESP_ERR_INVALID_ARG;
    return i2c_master_transmit_receive(pca9685_, &reg, 1, data, length, 100);
}

esp_err_t ServoController::WriteChannel(Joint joint, const uint8_t (&values)[4]) {
    const size_t index = static_cast<size_t>(joint);
    const uint8_t reg = kPcaLed0OnLow + kPcaChannels[index] * 4;
    // A bus glitch from servo inrush can land an ACKed write with corrupted
    // bytes, leaving one leg at its old pose until the command is repeated;
    // read the registers back and rewrite until they match.
    esp_err_t error = ESP_FAIL;
    for (int attempt = 1; attempt <= kI2cWriteAttempts; ++attempt) {
        error = WriteRegister(reg, values, sizeof(values));
        if (error != ESP_OK) continue;
        uint8_t readback[4] = {};
        error = ReadRegister(reg, readback, sizeof(readback));
        if (error == ESP_OK && memcmp(readback, values, sizeof(values)) == 0) {
            std::copy(std::begin(values), std::end(values), channel_registers_[index].begin());
            return ESP_OK;
        }
        if (error == ESP_OK) error = ESP_ERR_INVALID_RESPONSE;
        ESP_LOGW(kLogTag, "channel %u (%s) verify failed (attempt %d/%d): %s",
                 static_cast<unsigned>(kPcaChannels[index]), JointName(joint), attempt,
                 kI2cWriteAttempts, esp_err_to_name(error));
    }
    return error;
}

esp_err_t ServoController::Initialize() {
    mutex_ = xSemaphoreCreateMutex();
    if (mutex_ == nullptr) return ESP_ERR_NO_MEM;

    i2c_master_bus_config_t bus_config = {};
    bus_config.i2c_port = I2C_NUM_0;
    bus_config.sda_io_num = kI2cSda;
    bus_config.scl_io_num = kI2cScl;
    bus_config.clk_source = I2C_CLK_SRC_DEFAULT;
    bus_config.glitch_ignore_cnt = 7;
    bus_config.flags.enable_internal_pullup = true;
    ESP_RETURN_ON_ERROR(i2c_new_master_bus(&bus_config, &i2c_bus_), kLogTag,
                        "create I2C bus");

    i2c_device_config_t device_config = {};
    device_config.dev_addr_length = I2C_ADDR_BIT_LEN_7;
    device_config.device_address = kPca9685Address;
    device_config.scl_speed_hz = kI2cFrequencyHz;
    ESP_RETURN_ON_ERROR(i2c_master_bus_add_device(i2c_bus_, &device_config, &pca9685_),
                        kLogTag, "add PCA9685");

    const uint8_t sleep = 0x10;
    const uint8_t prescale = kPcaPrescale50Hz;
    const uint8_t wake = 0x00;
    const uint8_t restart_auto_increment = 0xa1;
    ESP_RETURN_ON_ERROR(WriteRegister(kPcaMode1, &sleep, 1), kLogTag, "sleep PCA9685");
    ESP_RETURN_ON_ERROR(WriteRegister(kPcaPrescale, &prescale, 1), kLogTag,
                        "set PCA9685 frequency");
    ESP_RETURN_ON_ERROR(WriteRegister(kPcaMode1, &wake, 1), kLogTag, "wake PCA9685");
    vTaskDelay(pdMS_TO_TICKS(5));
    ESP_RETURN_ON_ERROR(WriteRegister(kPcaMode1, &restart_auto_increment, 1), kLogTag,
                        "restart PCA9685");

    ready_ = true;
    ESP_RETURN_ON_ERROR(DisableAll(), kLogTag, "disable outputs at startup");
    ESP_RETURN_ON_ERROR(DisableGimbal(), kLogTag, "disable gimbal at startup");
    ESP_LOGI(kLogTag, "PCA9685 ready at 0x%02x; servos on CH0-CH14 (even channels), "
             "all outputs disabled", kPca9685Address);
    ESP_LOGI(kLogTag, "camera gimbal: pan on CH%u (%d-%d), tilt on CH%u (%d-%d), off",
             kGimbalAxes[0].channel, kGimbalAxes[0].min_angle, kGimbalAxes[0].max_angle,
             kGimbalAxes[1].channel, kGimbalAxes[1].min_angle, kGimbalAxes[1].max_angle);
    ESP_LOGI(kLogTag, "servo pulse range %u-%u us (90 degrees = %u us)", kServoMinUs,
             kServoMaxUs, (kServoMinUs + kServoMaxUs) / 2);
    return ESP_OK;
}

esp_err_t ServoController::SetChannelTicks(Joint joint, uint16_t ticks) {
    if (!IsValidJoint(joint) || ticks > 4095) return ESP_ERR_INVALID_ARG;
    const uint8_t values[4] = {
        0x00, 0x00, static_cast<uint8_t>(ticks & 0xff),
        static_cast<uint8_t>((ticks >> 8) & 0x0f),
    };
    return WriteChannel(joint, values);
}

esp_err_t ServoController::SetAngle(Joint joint, int logical_angle) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (!IsValidJoint(joint)) return ESP_ERR_INVALID_ARG;
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;

    const size_t index = static_cast<size_t>(joint);
    const ServoCalibration& calibration = calibration_[index];
    logical_angle = std::clamp(logical_angle, static_cast<int>(calibration.min_angle),
                               static_cast<int>(calibration.max_angle));
    int physical_angle = logical_angle + calibration.trim_degrees;
    physical_angle = std::clamp(physical_angle, 0, 180);
    if (calibration.reversed) physical_angle = 180 - physical_angle;

    const esp_err_t error = SetChannelTicks(joint, AngleToTicks(physical_angle));
    if (error == ESP_OK) last_logical_angle_[index] = logical_angle;
    return error;
}

esp_err_t ServoController::Disable(Joint joint) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (!IsValidJoint(joint)) return ESP_ERR_INVALID_ARG;
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
    // OFF_H bit 4 requests full-off for this PCA9685 channel.
    const uint8_t values[4] = {0x00, 0x00, 0x00, 0x10};
    const esp_err_t error = WriteChannel(joint, values);
    if (error == ESP_OK) last_logical_angle_[static_cast<size_t>(joint)] = -1;
    return error;
}

esp_err_t ServoController::DisableAll() {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    for (size_t i = 0; i < kJointCount; ++i) {
        ESP_RETURN_ON_ERROR(Disable(static_cast<Joint>(i)), kLogTag, "disable channel %u",
                            static_cast<unsigned>(kPcaChannels[i]));
    }
    return ESP_OK;
}

esp_err_t ServoController::SetCalibration(Joint joint, const ServoCalibration& calibration) {
    if (!IsValidJoint(joint) || calibration.trim_degrees < -90 ||
        calibration.trim_degrees > 90 || calibration.min_angle > calibration.max_angle ||
        calibration.max_angle > 180) {
        return ESP_ERR_INVALID_ARG;
    }
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
    calibration_[static_cast<size_t>(joint)] = calibration;
    return ESP_OK;
}

ServoCalibration ServoController::GetCalibration(Joint joint) const {
    if (!IsValidJoint(joint)) return {};
    MutexLock lock(mutex_);
    if (!lock.locked()) return {};
    return calibration_[static_cast<size_t>(joint)];
}

ServoSelfTestResult ServoController::SelfTest() {
    ServoSelfTestResult result;
    if (!ready_) return result;
    MutexLock lock(mutex_);
    if (!lock.locked()) return result;
    // A PCA9685 that lost power resets to its default prescale, so this also
    // catches brownouts on the logic supply.
    uint8_t prescale = 0;
    result.driver_ok = ReadRegister(kPcaPrescale, &prescale, 1) == ESP_OK &&
                       prescale == kPcaPrescale50Hz;
    if (!result.driver_ok) {
        ESP_LOGW(kLogTag, "self-test: PCA9685 unreachable or reset (prescale %u)", prescale);
        return result;
    }
    for (size_t index = 0; index < kJointCount; ++index) {
        std::array<uint8_t, 4> registers{};
        if (ReadRegister(kPcaLed0OnLow + kPcaChannels[index] * 4, registers.data(),
                         registers.size()) == ESP_OK &&
            registers == channel_registers_[index]) {
            result.channel_ok_mask |= static_cast<uint8_t>(1u << index);
        } else {
            ESP_LOGW(kLogTag, "self-test: channel %u (%s) register mismatch",
                     static_cast<unsigned>(kPcaChannels[index]),
                     JointName(static_cast<Joint>(index)));
        }
    }
    return result;
}

int ServoController::LastLogicalAngle(Joint joint) const {
    if (!IsValidJoint(joint)) return -1;
    MutexLock lock(mutex_);
    if (!lock.locked()) return -1;
    return last_logical_angle_[static_cast<size_t>(joint)];
}

esp_err_t ServoController::SetGimbal(GimbalAxis axis, float angle) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    const size_t index = static_cast<size_t>(axis);
    if (index >= kGimbalAxisCount) return ESP_ERR_INVALID_ARG;
    const GimbalAxisConfig& config = kGimbalAxes[index];
    angle = std::clamp(angle, static_cast<float>(config.min_angle),
                       static_cast<float>(config.max_angle));
    const float physical = config.reversed ? 180.0f - angle : angle;
    const float pulse_us = kServoMinUs + (kServoMaxUs - kServoMinUs) * physical / 180.0f;
    const auto ticks = static_cast<uint16_t>(std::lround(pulse_us * 4096.0f / 20000.0f));
    const uint8_t values[4] = {
        0x00, 0x00, static_cast<uint8_t>(ticks & 0xff),
        static_cast<uint8_t>((ticks >> 8) & 0x0f),
    };
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
    const esp_err_t error =
        WriteRegister(kPcaLed0OnLow + config.channel * 4, values, sizeof(values));
    if (error == ESP_OK) gimbal_angle_[index] = static_cast<int>(std::lround(angle));
    return error;
}

void ServoController::GimbalLimits(GimbalAxis axis, float* min_angle, float* max_angle) {
    const size_t index = std::min(static_cast<size_t>(axis), kGimbalAxisCount - 1);
    *min_angle = static_cast<float>(kGimbalAxes[index].min_angle);
    *max_angle = static_cast<float>(kGimbalAxes[index].max_angle);
}

esp_err_t ServoController::DisableGimbal() {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
    // OFF_H bit 4 requests full-off for this PCA9685 channel.
    const uint8_t values[4] = {0x00, 0x00, 0x00, 0x10};
    for (size_t i = 0; i < kGimbalAxisCount; ++i) {
        ESP_RETURN_ON_ERROR(
            WriteRegister(kPcaLed0OnLow + kGimbalAxes[i].channel * 4, values, sizeof(values)),
            kLogTag, "disable gimbal channel %u", static_cast<unsigned>(kGimbalAxes[i].channel));
        gimbal_angle_[i] = -1;
    }
    return ESP_OK;
}

int ServoController::GimbalAngle(GimbalAxis axis) const {
    if (static_cast<size_t>(axis) >= kGimbalAxisCount) return -1;
    MutexLock lock(mutex_);
    if (!lock.locked()) return -1;
    return gimbal_angle_[static_cast<size_t>(axis)];
}

}  // namespace sesame
