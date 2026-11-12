#pragma once

#include <cstdint>

namespace sesame {

enum class ChargeState : uint8_t { None, Pre, Fast, Taper, Done };
enum class BatteryLevel : uint8_t { Ok, Low, Critical };

const char* ChargeStateName(ChargeState state);
const char* BatteryLevelName(BatteryLevel level);

// One charger reading.
struct PowerSample {
    bool battery = false;  // a battery is connected
    bool usb = false;      // USB-C input power is good
    uint16_t battery_mv = 0;
    int16_t battery_ma = 0;  // + charging, - discharging
    ChargeState charge = ChargeState::None;
};

// Charge percentage of a Li-ion cell at rest, interpolated from a typical
// NMC open-circuit voltage curve.
uint8_t CellPercent(int cell_mv);

// Turns one reading per second into a charge percentage and a battery level.
// Plain C++ so it can be tested on the host (tools/power_test).
class BatteryEstimator {
public:
    // Cells, wiring and protection FETs; corrects the terminal voltage under
    // load or charge to an open-circuit estimate.
    static constexpr int kPackResistanceMilliohm = 200;
    // Per-cell open-circuit thresholds (about 10 % and 3 %), and the level
    // both must climb back to before they clear.
    static constexpr int kLowCellMv = 3600;
    static constexpr int kCriticalCellMv = 3400;
    static constexpr int kRecoverCellMv = 3650;
    // Running on battery, a loaded voltage this low for this many readings
    // in a row is also critical, before the pack protection cuts out.
    static constexpr int kSagCellMv = 3200;
    static constexpr int kSagSamples = 3;

    explicit BatteryEstimator(uint8_t cells = 2) : cells_(cells) {}
    void SetCells(uint8_t cells) { cells_ = cells == 0 ? 1 : cells; }
    uint8_t cells() const { return cells_; }

    void Update(const PowerSample& sample);
    // 0 while no battery is connected.
    uint8_t percent() const { return percent_; }
    BatteryLevel level() const { return level_; }
    // Filtered open-circuit estimate of the whole pack; 0 without a battery.
    int rested_mv() const { return rested_mv_; }

private:
    uint8_t cells_;
    int rested_mv_ = 0;
    uint8_t percent_ = 0;
    BatteryLevel level_ = BatteryLevel::Ok;
    int sag_count_ = 0;
};

}  // namespace sesame
