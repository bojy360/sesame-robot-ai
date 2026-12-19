#include "power_monitor.hpp"
#include "ina226_sample.hpp"

#include <cstdio>
#include <cstring>

extern "C" {
#include "esp_check.h"
#include "esp_log.h"
}

namespace sesame {

namespace {

constexpr const char* kLogTag = "sesame_power";
constexpr int kTimeoutMs = 50;
// Readings that may fail in a row before the status is reported stale.
constexpr int kMaxFailures = 5;
constexpr uint8_t kInaAddress = 0x41;
// Continuous shunt/bus conversion, 16-sample averaging, 1.1ms per ADC.
constexpr uint16_t kInaConfig = 0x4527;

constexpr uint8_t kRegRecharge = 0x0A;     // CELL in bits 7:6
constexpr uint8_t kRegControl1 = 0x10;     // WD_RST bit 3
constexpr uint8_t kRegControl5 = 0x14;     // EN_IBAT bit 5
constexpr uint8_t kRegStatus0 = 0x1B;      // through FAULT_Status_1 (0x21)
constexpr uint8_t kRegAdcControl = 0x2E;
constexpr uint8_t kRegIbusAdc = 0x31;      // through TDIE_ADC (0x41..0x42)
constexpr uint8_t kRegPartInfo = 0x48;

constexpr uint8_t kWdRst = 1 << 3;
constexpr uint8_t kEnIbat = 1 << 5;
// ADC_EN, one-shot, 13-bit: about 6 ms per channel.
constexpr uint8_t kAdcOneShot = 0xE0;
constexpr uint8_t kAdcDone = 1 << 5;
constexpr uint8_t kPartBq25798 = 0x3 << 3;

// Poll() fails quietly; TaskLoop() logs once when readings go stale.
#define RETURN_IF_ERROR(expression)          \
    do {                                    \
        const esp_err_t error_ = expression; \
        if (error_ != ESP_OK) return error_; \
    } while (0)

uint16_t Be16(const uint8_t* data) { return static_cast<uint16_t>(data[0] << 8 | data[1]); }

ChargeState DecodeCharge(uint8_t status1) {
    switch (status1 >> 5) {
        case 1:  // trickle
        case 2: return ChargeState::Pre;
        case 3: return ChargeState::Fast;
        case 4:
        case 6: return ChargeState::Taper;  // CV and top-off
        case 7: return ChargeState::Done;
        default: return ChargeState::None;
    }
}

}  // namespace

int FormatPowerFields(const PowerStatus& status, char* output, size_t size) {
    return snprintf(output, size,
                    "\"bat\":%s,\"pct\":%u,\"mv\":%u,\"ma\":%d,\"usb\":%s,\"charge\":\"%s\","
                    "\"level\":\"%s\",\"fault\":%u,\"stale\":%s",
                    status.battery ? "true" : "false", status.percent, status.battery_mv,
                    status.battery_ma, status.usb ? "true" : "false",
                    ChargeStateName(status.charge), BatteryLevelName(status.level),
                    status.faults, status.valid ? "false" : "true");
}

esp_err_t PowerMonitor::Start(i2c_master_bus_handle_t bus) {
    ESP_RETURN_ON_FALSE(bus != nullptr, ESP_ERR_INVALID_STATE, kLogTag, "no I2C bus");
    uint8_t address = kAddress;
    if (i2c_master_probe(bus, address, kTimeoutMs) != ESP_OK) {
        address = kInaAddress;
        if (i2c_master_probe(bus, address, kTimeoutMs) != ESP_OK) return ESP_ERR_NOT_FOUND;
    }
    ina226_ = address == kInaAddress;
    const i2c_device_config_t config = {
        .dev_addr_length = I2C_ADDR_BIT_LEN_7,
        .device_address = address,
        .scl_speed_hz = 400000,
        .scl_wait_us = 0,
        .flags = {},
    };
    ESP_RETURN_ON_ERROR(i2c_master_bus_add_device(bus, &config, &device_), kLogTag,
                        "add power monitor");
    if (ina226_) {
        uint8_t manufacturer[2] = {}, die[2] = {};
        esp_err_t result = Read(0xFE, manufacturer, sizeof(manufacturer));
        if (result == ESP_OK) result = Read(0xFF, die, sizeof(die));
        if (result != ESP_OK || Be16(manufacturer) != 0x5449 || (Be16(die) & 0xFFFE) != 0x2260) {
            ESP_LOGW(kLogTag, "device at 0x41 is not an INA226");
            i2c_master_bus_rm_device(device_);
            device_ = nullptr;
            return ESP_ERR_NOT_FOUND;
        }
        const uint8_t config[] = {0x00, static_cast<uint8_t>(kInaConfig >> 8),
                                  static_cast<uint8_t>(kInaConfig)};
        result = i2c_master_transmit(device_, config, sizeof(config), kTimeoutMs);
        if (result != ESP_OK) {
            i2c_master_bus_rm_device(device_);
            device_ = nullptr;
            return result;
        }
        estimator_.SetCells(2);  // V4.1 is a 2S battery-only board.
        ESP_LOGI(kLogTag, "INA226 ready, 2S battery, 10mOhm shunt; USB data only");
    } else {
        uint8_t part = 0;
        uint8_t recharge = 0;
        esp_err_t result = Read(kRegPartInfo, &part, 1);
        if (result == ESP_OK) result = Read(kRegRecharge, &recharge, 1);
        if (result != ESP_OK || (part & 0x38) != kPartBq25798) {
            ESP_LOGW(kLogTag, "device at 0x%02X is not a BQ25798 (PART_INFO 0x%02X)", kAddress, part);
            i2c_master_bus_rm_device(device_);
            device_ = nullptr;
            return ESP_ERR_NOT_FOUND;
        }
        estimator_.SetCells((recharge >> 6) + 1);
        ESP_LOGI(kLogTag, "BQ25798 ready, %us battery", estimator_.cells());
    }
    if (xTaskCreate(TaskEntry, "sesame_power", 3072, this, 4, &task_) != pdPASS) {
        return ESP_ERR_NO_MEM;
    }
    return ESP_OK;
}

PowerStatus PowerMonitor::status() const {
    taskENTER_CRITICAL(&lock_);
    const PowerStatus copy = status_;
    taskEXIT_CRITICAL(&lock_);
    return copy;
}

void PowerMonitor::TaskEntry(void* context) { static_cast<PowerMonitor*>(context)->TaskLoop(); }

void PowerMonitor::TaskLoop() {
    TickType_t wake = xTaskGetTickCount();
    while (true) {
        PowerStatus reading = status();
        if (Poll(&reading) == ESP_OK) {
            failures_ = 0;
            reading.valid = true;
        } else if (++failures_ >= kMaxFailures) {
            if (failures_ == kMaxFailures) ESP_LOGW(kLogTag, "power monitor not answering");
            reading = status();
            reading.valid = false;
        } else {
            reading = status();
        }
        taskENTER_CRITICAL(&lock_);
        status_ = reading;
        taskEXIT_CRITICAL(&lock_);
        // A stale reading keeps the last level: a failing bus must neither
        // lock a healthy robot nor release a flat one.
        if (reading.valid) ApplyLevel(reading.level);
        vTaskDelayUntil(&wake, pdMS_TO_TICKS(kPeriodMs));
    }
}

esp_err_t PowerMonitor::Poll(PowerStatus* status) {
    if (ina226_) return PollIna226(status);
    // Feeding the watchdog keeps EN_IBAT and the ADC settings; if this
    // firmware stops, the charger falls back to its defaults (ADC off).
    RETURN_IF_ERROR(SetBits(kRegControl1, kWdRst));
    // Without EN_IBAT the discharge current reads 0 on battery.
    RETURN_IF_ERROR(SetBits(kRegControl5, kEnIbat));
    RETURN_IF_ERROR(Write(kRegAdcControl, kAdcOneShot));
    bool done = false;
    for (int i = 0; i < 30 && !done; ++i) {
        vTaskDelay(pdMS_TO_TICKS(10));
        uint8_t status3 = 0;
        RETURN_IF_ERROR(Read(kRegStatus0 + 3, &status3, 1));
        done = (status3 & kAdcDone) != 0;
    }
    if (!done) return ESP_ERR_TIMEOUT;

    uint8_t flags[7] = {};  // 0x1B..0x21
    RETURN_IF_ERROR(Read(kRegStatus0, flags, sizeof(flags)));
    uint8_t adc[0x43 - kRegIbusAdc] = {};  // 0x31..0x42
    RETURN_IF_ERROR(Read(kRegIbusAdc, adc, sizeof(adc)));
    auto adc16 = [&](uint8_t reg) { return Be16(adc + (reg - kRegIbusAdc)); };

    PowerSample sample;
    sample.usb = (flags[0] & (1 << 3)) != 0;      // PG_STAT
    sample.battery = (flags[2] & (1 << 0)) != 0;  // VBAT_PRESENT_STAT
    sample.charge = DecodeCharge(flags[1]);
    sample.battery_mv = adc16(0x3B);
    sample.battery_ma = static_cast<int16_t>(adc16(0x33));
    const int cells = estimator_.cells();
    if (sample.battery && (sample.battery_mv < 2000 * cells || sample.battery_mv > 4600 * cells)) {
        ESP_LOGW(kLogTag, "implausible VBAT %u mV", sample.battery_mv);
        return ESP_ERR_INVALID_RESPONSE;
    }
    estimator_.Update(sample);

    status->battery = sample.battery;
    status->usb = sample.usb;
    status->battery_mv = sample.battery_mv;
    status->battery_ma = sample.battery_ma;
    status->usb_mv = adc16(0x35);
    status->system_mv = adc16(0x3D);
    status->charger_temp_c = static_cast<int16_t>(adc16(0x41)) / 2;
    status->percent = estimator_.percent();
    status->cells = estimator_.cells();
    status->charge = sample.charge;
    status->level = estimator_.level();
    status->faults = static_cast<uint16_t>((flags[5] & 0x7F) << 8 | flags[6]);
    return ESP_OK;
}

// INA226 registers are separate big-endian 16-bit values (no auto-increment).
// Use the raw shunt register, so current does not depend on a calibration
// register that is zero after reset. 2.5uV/LSB / 10mOhm = 0.25mA/LSB.
esp_err_t PowerMonitor::PollIna226(PowerStatus* status) {
    uint8_t config[2] = {}, bus[2] = {}, shunt[2] = {}, mask[2] = {};
    RETURN_IF_ERROR(Read(0x00, config, sizeof(config)));
    if (Be16(config) != kInaConfig) {
        const uint8_t restore[] = {0x00, static_cast<uint8_t>(kInaConfig >> 8),
                                   static_cast<uint8_t>(kInaConfig)};
        RETURN_IF_ERROR(i2c_master_transmit(device_, restore, sizeof(restore), kTimeoutMs));
        return ESP_ERR_NOT_FINISHED;  // Wait for fresh conversions after reset.
    }
    RETURN_IF_ERROR(Read(0x06, mask, sizeof(mask)));
    if ((Be16(mask) & (1 << 3)) == 0) return ESP_ERR_NOT_FINISHED;
    RETURN_IF_ERROR(Read(0x02, bus, sizeof(bus)));
    RETURN_IF_ERROR(Read(0x01, shunt, sizeof(shunt)));
    PowerSample sample;
    uint16_t system_mv = 0;
    if (!DecodeIna226Sample(Be16(bus), Be16(shunt), &sample, &system_mv)) {
        return ESP_ERR_INVALID_RESPONSE;
    }
    estimator_.Update(sample);
    *status = {};
    status->battery = true;
    status->battery_mv = sample.battery_mv;
    status->battery_ma = sample.battery_ma;
    status->system_mv = system_mv;
    status->percent = estimator_.percent();
    status->cells = 2;
    status->charge = ChargeState::None;
    status->level = estimator_.level();
    return ESP_OK;
}

void PowerMonitor::ApplyLevel(BatteryLevel level) {
    if (level == applied_level_) return;
    const BatteryLevel previous = applied_level_;
    applied_level_ = level;
    if (level == BatteryLevel::Critical) {
        ESP_LOGW(kLogTag, "battery critical: servos off, motion locked until charged");
        motion_.SetPowerLock(true);
        MotionRequest off{MotionCommand::Disable, Joint::R1, 90};
        strlcpy(off.face_override, "sleepy", sizeof(off.face_override));
        motion_.Submit(off);
        gimbal_.Off();
    } else if (previous == BatteryLevel::Critical) {
        ESP_LOGI(kLogTag, "battery recovered: motion unlocked");
        motion_.SetPowerLock(false);
    }
    if (level == BatteryLevel::Low) ESP_LOGW(kLogTag, "battery low");
}

esp_err_t PowerMonitor::Read(uint8_t reg, uint8_t* data, size_t length) {
    return i2c_master_transmit_receive(device_, &reg, 1, data, length, kTimeoutMs);
}

esp_err_t PowerMonitor::Write(uint8_t reg, uint8_t value) {
    const uint8_t data[2] = {reg, value};
    return i2c_master_transmit(device_, data, sizeof(data), kTimeoutMs);
}

esp_err_t PowerMonitor::SetBits(uint8_t reg, uint8_t bits) {
    uint8_t value = 0;
    RETURN_IF_ERROR(Read(reg, &value, 1));
    return Write(reg, value | bits);
}

}  // namespace sesame
