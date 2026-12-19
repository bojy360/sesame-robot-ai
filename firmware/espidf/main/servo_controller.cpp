#include "servo_controller.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

#ifdef SESAME_SERVO_GPIO
#include "oled_display.hpp"
#endif

extern "C" {
#ifdef SESAME_SERVO_GPIO
#include "driver/gpio.h"
#include "driver/mcpwm_prelude.h"
#endif
#include "esp_check.h"
#include "sdkconfig.h"
#include "esp_log.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_servo";
constexpr uint32_t kServoPeriodUs = 20000;
// Logical 0-180 degrees map onto the configured pulse range.
constexpr uint16_t kServoMinUs = CONFIG_SESAME_SERVO_MIN_US;
constexpr uint16_t kServoMaxUs = CONFIG_SESAME_SERVO_MAX_US;
static_assert(kServoMinUs < kServoMaxUs, "servo pulse range is empty");

#ifndef SESAME_SERVO_GPIO
constexpr gpio_num_t kI2cSda = GPIO_NUM_8;
constexpr gpio_num_t kI2cScl = GPIO_NUM_9;
constexpr uint8_t kPca9685Address = 0x40;
constexpr uint32_t kI2cFrequencyHz = 400000;
constexpr int kI2cWriteAttempts = 3;
constexpr uint8_t kPcaMode1 = 0x00;
constexpr uint8_t kPcaPrescale = 0xfe;
constexpr uint8_t kPcaLed0OnLow = 0x06;
// 25 MHz oscillator, 4096 ticks and 50 Hz output gives prescale 121.
constexpr uint8_t kPcaPrescale50Hz = 121;
#endif

constexpr std::array<const char*, kJointCount> kJointNames = {
    "R1", "R2", "L1", "L2", "R4", "R3", "L3", "L4",
};
#ifdef SESAME_SERVO_GPIO
// Distro V4.1 Lite S0-S9: joints followed by pan and tilt.
// GPIO 14-18 are underside pads on the SuperMini.
constexpr std::array<int, kJointCount + kGimbalAxisCount> kServoGpios = {
    1, 2, 4, 5, 6, 14, 15, 16, 17, 18,
};
// ESP32-S3 has two groups of three operators, with two comparator/generator
// pairs per operator.
constexpr size_t kOutputsPerOperator = 2;
constexpr size_t kOutputsPerGroup = 3 * kOutputsPerOperator;
static_assert(kServoGpios.size() <= 2 * kOutputsPerGroup);
static_assert(kServoGpios.size() % kOutputsPerOperator == 0);

constexpr bool ServoPinsAvailable() {
    constexpr OledPins display;
    for (size_t i = 0; i < kServoGpios.size(); ++i) {
        const int pin = kServoGpios[i];
        // Keep GPIO0/3 and GPIO19/20 free for boot and native USB.
        if (pin < 1 || pin > 18 || pin == 3 || pin == display.sclk ||
            pin == display.mosi || pin == display.reset || pin == display.dc ||
            pin == display.cs_or_bl) {
            return false;
        }
        for (size_t j = 0; j < i; ++j) {
            if (kServoGpios[j] == pin) return false;
        }
    }
    return true;
}
static_assert(ServoPinsAvailable(), "servo GPIOs must be distinct and free");
#else
// Servos plug into every other PCA9685 header (CH0, CH2, ... CH14) so the
// connectors are not packed side by side; indexed by Joint.
constexpr std::array<uint8_t, kJointCount> kPcaChannels = {0, 2, 4, 6, 8, 10, 12, 14};
static_assert(kPcaChannels.back() < 16, "PCA9685 has 16 channels");
#endif

// See the "Camera gimbal" Kconfig menu.
struct GimbalAxisConfig {
    int min_angle;
    int max_angle;
    bool reversed;
};
#ifdef CONFIG_SESAME_GIMBAL_PAN_REVERSED
constexpr bool kGimbalPanReversed = true;
#else
constexpr bool kGimbalPanReversed = false;
#endif
#ifdef CONFIG_SESAME_GIMBAL_TILT_FLIPPED
constexpr bool kGimbalTiltReversed = true;
#else
constexpr bool kGimbalTiltReversed = false;
#endif
constexpr std::array<GimbalAxisConfig, kGimbalAxisCount> kGimbalAxes = {{
    {CONFIG_SESAME_GIMBAL_PAN_MIN,
     CONFIG_SESAME_GIMBAL_PAN_MAX, kGimbalPanReversed},
    {CONFIG_SESAME_GIMBAL_TILT_MIN,
     CONFIG_SESAME_GIMBAL_TILT_MAX, kGimbalTiltReversed},
}};
constexpr int kGimbalCenter = 90;

#ifndef SESAME_SERVO_GPIO
constexpr std::array<uint8_t, kGimbalAxisCount> kPcaGimbalChannels = {
    CONFIG_SESAME_GIMBAL_PAN_CHANNEL, CONFIG_SESAME_GIMBAL_TILT_CHANNEL,
};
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
#endif
static_assert(CONFIG_SESAME_GIMBAL_PAN_MIN <= kGimbalCenter &&
                  kGimbalCenter <= CONFIG_SESAME_GIMBAL_PAN_MAX &&
                  CONFIG_SESAME_GIMBAL_TILT_MIN <= kGimbalCenter &&
                  kGimbalCenter <= CONFIG_SESAME_GIMBAL_TILT_MAX,
              "gimbal limits must include the 90 degree center");

uint32_t AngleToPulseUs(int physical_angle) {
    return kServoMinUs + (static_cast<uint32_t>(kServoMaxUs - kServoMinUs) * physical_angle) / 180;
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

#ifdef SESAME_SERVO_GPIO
esp_err_t ServoController::InitializeGpio() {
    // Share one 1 MHz timer per group. Each operator drives two independent
    // signals, each with its own comparator and generator.
    size_t index = 0;
    for (int group = 0; index < kServoGpios.size(); ++group) {
        mcpwm_timer_config_t timer_config = {};
        timer_config.group_id = group;
        timer_config.clk_src = MCPWM_TIMER_CLK_SRC_DEFAULT;
        timer_config.resolution_hz = 1000000;
        timer_config.count_mode = MCPWM_TIMER_COUNT_MODE_UP;
        timer_config.period_ticks = kServoPeriodUs;
        mcpwm_timer_handle_t timer = nullptr;
        ESP_RETURN_ON_ERROR(mcpwm_new_timer(&timer_config, &timer), kLogTag, "create PWM timer");

        const size_t end = std::min(index + kOutputsPerGroup, kServoGpios.size());
        while (index < end) {
            mcpwm_operator_config_t operator_config = {};
            operator_config.group_id = group;
            operator_config.flags.update_gen_action_on_tez = true;
            mcpwm_oper_handle_t oper = nullptr;
            ESP_RETURN_ON_ERROR(mcpwm_new_operator(&operator_config, &oper), kLogTag,
                                "create PWM operator");
            ESP_RETURN_ON_ERROR(mcpwm_operator_connect_timer(oper, timer), kLogTag,
                                "connect PWM operator");

            for (size_t output = 0; output < kOutputsPerOperator; ++output, ++index) {
                auto& channel = gpio_channels_[index];
                mcpwm_comparator_config_t compare_config = {};
                compare_config.flags.update_cmp_on_tez = true;
                ESP_RETURN_ON_ERROR(mcpwm_new_comparator(oper, &compare_config, &channel.comparator),
                                    kLogTag, "create PWM comparator");
                mcpwm_generator_config_t generator_config = {};
                generator_config.gen_gpio_num = kServoGpios[index];
                ESP_RETURN_ON_ERROR(mcpwm_new_generator(oper, &generator_config, &channel.generator),
                                    kLogTag, "create PWM generator on GPIO%d", kServoGpios[index]);
                ESP_RETURN_ON_ERROR(gpio_pulldown_en(static_cast<gpio_num_t>(kServoGpios[index])),
                                    kLogTag, "enable pull-down on GPIO%d", kServoGpios[index]);
                ESP_RETURN_ON_ERROR(mcpwm_generator_set_action_on_compare_event(
                    channel.generator, MCPWM_GEN_COMPARE_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP,
                        channel.comparator, MCPWM_GEN_ACTION_LOW)), kLogTag, "configure pulse end");
                ESP_RETURN_ON_ERROR(SetGpioPulse(index, 0), kLogTag, "disable PWM output");
            }
        }
        ESP_RETURN_ON_ERROR(mcpwm_timer_enable(timer), kLogTag, "enable PWM timer");
        ESP_RETURN_ON_ERROR(mcpwm_timer_start_stop(timer, MCPWM_TIMER_START_NO_STOP), kLogTag,
                            "start PWM timer");
    }
    return ESP_OK;
}

esp_err_t ServoController::SetGpioPulse(size_t index, uint32_t pulse_us) {
    auto& channel = gpio_channels_[index];
    const bool enabled = pulse_us != 0;
    if (enabled) {
        ESP_RETURN_ON_ERROR(mcpwm_comparator_set_compare_value(channel.comparator, pulse_us),
                            kLogTag, "set pulse width");
        if (channel.enabled) return ESP_OK;
    }
    // Apply the rise action at the next frame boundary so enabling an output
    // cannot start a pulse in the middle of a frame.
    ESP_RETURN_ON_ERROR(mcpwm_generator_set_action_on_timer_event(
        channel.generator, MCPWM_GEN_TIMER_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP,
            MCPWM_TIMER_EVENT_EMPTY, enabled ? MCPWM_GEN_ACTION_HIGH : MCPWM_GEN_ACTION_LOW)),
        kLogTag, "configure pulse start");
    channel.enabled = enabled;
    return ESP_OK;
}
#else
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
#endif

esp_err_t ServoController::Initialize() {
    mutex_ = xSemaphoreCreateMutex();
    if (mutex_ == nullptr) return ESP_ERR_NO_MEM;

#ifdef SESAME_SERVO_GPIO
    ESP_RETURN_ON_ERROR(InitializeGpio(), kLogTag, "initialize direct servo PWM");
    ready_ = true;
    ESP_LOGI(kLogTag, "MCPWM ready: ten GPIO outputs at 50 Hz, all outputs disabled");
#else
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
             kPcaGimbalChannels[0], kGimbalAxes[0].min_angle, kGimbalAxes[0].max_angle,
             kPcaGimbalChannels[1], kGimbalAxes[1].min_angle, kGimbalAxes[1].max_angle);
#endif
    ESP_LOGI(kLogTag, "servo pulse range %u-%u us (90 degrees = %u us)", kServoMinUs,
             kServoMaxUs, (kServoMinUs + kServoMaxUs) / 2);
    return ESP_OK;
}

#ifndef SESAME_SERVO_GPIO
esp_err_t ServoController::SetChannelTicks(Joint joint, uint16_t ticks) {
    if (!IsValidJoint(joint) || ticks > 4095) return ESP_ERR_INVALID_ARG;
    const uint8_t values[4] = {
        0x00, 0x00, static_cast<uint8_t>(ticks & 0xff),
        static_cast<uint8_t>((ticks >> 8) & 0x0f),
    };
    return WriteChannel(joint, values);
}
#endif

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

    const uint32_t pulse_us = AngleToPulseUs(physical_angle);
#ifdef SESAME_SERVO_GPIO
    const esp_err_t error = SetGpioPulse(index, pulse_us);
#else
    const esp_err_t error = SetChannelTicks(joint, pulse_us * 4096 / kServoPeriodUs);
#endif
    if (error == ESP_OK) last_logical_angle_[index] = logical_angle;
    return error;
}

esp_err_t ServoController::Disable(Joint joint) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (!IsValidJoint(joint)) return ESP_ERR_INVALID_ARG;
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
#ifdef SESAME_SERVO_GPIO
    const esp_err_t error = SetGpioPulse(static_cast<size_t>(joint), 0);
#else
    // OFF_H bit 4 requests full-off for this PCA9685 channel.
    const uint8_t values[4] = {0x00, 0x00, 0x00, 0x10};
    const esp_err_t error = WriteChannel(joint, values);
#endif
    if (error == ESP_OK) last_logical_angle_[static_cast<size_t>(joint)] = -1;
    return error;
}

esp_err_t ServoController::DisableAll() {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    for (size_t i = 0; i < kJointCount; ++i) {
        const auto joint = static_cast<Joint>(i);
        ESP_RETURN_ON_ERROR(Disable(joint), kLogTag, "disable joint %s", JointName(joint));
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
#ifdef SESAME_SERVO_GPIO
    result.driver_ok = true;
    for (size_t index = 0; index < kJointCount; ++index) {
        if (gpio_channels_[index].generator != nullptr && gpio_channels_[index].comparator != nullptr) {
            result.channel_ok_mask |= static_cast<uint8_t>(1u << index);
        }
    }
#else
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
#endif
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
    MutexLock lock(mutex_);
    if (!lock.locked()) return ESP_ERR_TIMEOUT;
#ifdef SESAME_SERVO_GPIO
    const esp_err_t error = SetGpioPulse(kJointCount + index, std::lround(pulse_us));
#else
    const auto ticks = static_cast<uint16_t>(std::lround(pulse_us * 4096.0f / kServoPeriodUs));
    const uint8_t values[4] = {
        0x00, 0x00, static_cast<uint8_t>(ticks & 0xff),
        static_cast<uint8_t>((ticks >> 8) & 0x0f),
    };
    const esp_err_t error =
        WriteRegister(kPcaLed0OnLow + kPcaGimbalChannels[index] * 4, values, sizeof(values));
#endif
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
    for (size_t i = 0; i < kGimbalAxisCount; ++i) {
#ifdef SESAME_SERVO_GPIO
        const esp_err_t error = SetGpioPulse(kJointCount + i, 0);
#else
        // OFF_H bit 4 requests full-off for this PCA9685 channel.
        const uint8_t values[4] = {0x00, 0x00, 0x00, 0x10};
        const esp_err_t error = WriteRegister(kPcaLed0OnLow + kPcaGimbalChannels[i] * 4,
                                              values, sizeof(values));
#endif
        ESP_RETURN_ON_ERROR(error, kLogTag, "disable gimbal axis %u", static_cast<unsigned>(i));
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
