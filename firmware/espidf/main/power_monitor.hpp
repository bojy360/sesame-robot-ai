#pragma once

#include <cstddef>
#include <cstdint>

#include "battery_estimator.hpp"
#include "gimbal_controller.hpp"
#include "motion_controller.hpp"

extern "C" {
#include "driver/i2c_master.h"
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace sesame {

struct PowerStatus {
    bool valid = false;  // false until a reading succeeds, or after several fail
    bool battery = false;
    bool usb = false;
    uint16_t battery_mv = 0;
    int16_t battery_ma = 0;  // + charging, - discharging
    uint16_t usb_mv = 0;
    uint16_t system_mv = 0;  // SYS, before the power switch
    int16_t charger_temp_c = 0;
    uint8_t percent = 0;
    uint8_t cells = 2;
    ChargeState charge = ChargeState::None;
    BatteryLevel level = BatteryLevel::Ok;
    // FAULT_Status_0 (without the IBAT regulation flag) << 8 | FAULT_Status_1.
    uint16_t faults = 0;
};

// Writes the protocol fields shared by the BLE `battery` operation and event
// and `/api/status`: "bat":…,"pct":…,"mv":…,"ma":…,"usb":…,"charge":…,
// "level":…,"fault":…,"stale":… (no braces). Returns the snprintf length.
int FormatPowerFields(const PowerStatus& status, char* output, size_t size);

// BQ25798 (V4.0, 0x6B) or INA226 (V4.1, 0x41) on the servo I2C bus: voltage and
// current, charge state and a percentage once a second. When the battery is
// critical it stops the legs, turns all servos off and refuses motion until
// the battery has been charged a little. Only reads the charger, except for
// feeding its watchdog and enabling battery-current sensing and the ADC.
class PowerMonitor {
public:
    static constexpr uint8_t kAddress = 0x6B;
    static constexpr uint32_t kPeriodMs = 1000;

    PowerMonitor(MotionController& motion, GimbalController& gimbal)
        : motion_(motion), gimbal_(gimbal) {}

    // ESP_ERR_NOT_FOUND when neither supported power monitor answers.
    esp_err_t Start(i2c_master_bus_handle_t bus);
    bool present() const { return device_ != nullptr; }
    PowerStatus status() const;

private:
    static void TaskEntry(void* context);
    void TaskLoop();
    esp_err_t Poll(PowerStatus* status);
    esp_err_t PollIna226(PowerStatus* status);
    esp_err_t Read(uint8_t reg, uint8_t* data, size_t length);
    esp_err_t Write(uint8_t reg, uint8_t value);
    esp_err_t SetBits(uint8_t reg, uint8_t bits);
    void ApplyLevel(BatteryLevel level);

    MotionController& motion_;
    GimbalController& gimbal_;
    i2c_master_dev_handle_t device_ = nullptr;
    bool ina226_ = false;
    TaskHandle_t task_ = nullptr;
    mutable portMUX_TYPE lock_ = portMUX_INITIALIZER_UNLOCKED;
    PowerStatus status_;
    BatteryEstimator estimator_;
    BatteryLevel applied_level_ = BatteryLevel::Ok;
    int failures_ = 0;
};

}  // namespace sesame
