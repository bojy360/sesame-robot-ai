#include "battery_estimator.hpp"

namespace sesame {

namespace {

struct CurvePoint {
    int cell_mv;
    int percent;
};

constexpr CurvePoint kCurve[] = {
    {3300, 0},  {3450, 5},  {3600, 10}, {3680, 20}, {3740, 30},  {3780, 40},
    {3830, 50}, {3880, 60}, {3940, 70}, {4000, 80}, {4080, 90}, {4180, 100},
};

}  // namespace

const char* ChargeStateName(ChargeState state) {
    switch (state) {
        case ChargeState::Pre: return "pre";
        case ChargeState::Fast: return "fast";
        case ChargeState::Taper: return "taper";
        case ChargeState::Done: return "done";
        case ChargeState::None: break;
    }
    return "none";
}

const char* BatteryLevelName(BatteryLevel level) {
    switch (level) {
        case BatteryLevel::Low: return "low";
        case BatteryLevel::Critical: return "critical";
        case BatteryLevel::Ok: break;
    }
    return "ok";
}

uint8_t CellPercent(int cell_mv) {
    constexpr int kPoints = sizeof(kCurve) / sizeof(kCurve[0]);
    if (cell_mv <= kCurve[0].cell_mv) return 0;
    if (cell_mv >= kCurve[kPoints - 1].cell_mv) return 100;
    for (int i = 1; i < kPoints; ++i) {
        if (cell_mv < kCurve[i].cell_mv) {
            const CurvePoint& a = kCurve[i - 1];
            const CurvePoint& b = kCurve[i];
            const int span = b.cell_mv - a.cell_mv;
            return static_cast<uint8_t>(a.percent + ((b.percent - a.percent) *
                                                         (cell_mv - a.cell_mv) + span / 2) /
                                                            span);
        }
    }
    return 100;
}

void BatteryEstimator::Update(const PowerSample& sample) {
    if (!sample.battery) {
        rested_mv_ = 0;
        percent_ = 0;
        level_ = BatteryLevel::Ok;
        sag_count_ = 0;
        return;
    }
    const int rested = sample.battery_mv -
                       sample.battery_ma * kPackResistanceMilliohm / 1000;
    const bool first = rested_mv_ == 0;
    // About 8 s time constant: smooths servo current bursts.
    rested_mv_ = first ? rested : rested_mv_ + (rested - rested_mv_) / 8;
    const int cell_mv = rested_mv_ / cells_;

    uint8_t percent = sample.charge == ChargeState::Done ? 100 : CellPercent(cell_mv);
    const bool discharging = !sample.usb && sample.charge == ChargeState::None;
    // On battery the reading only goes down, unless the battery was swapped
    // for a fuller one.
    if (!first && discharging && percent > percent_ && percent < percent_ + 5) percent = percent_;
    percent_ = percent;

    const bool sagging = !sample.usb && sample.battery_mv < kSagCellMv * cells_;
    sag_count_ = sagging ? sag_count_ + 1 : 0;

    if (cell_mv < kCriticalCellMv || sag_count_ >= kSagSamples) {
        level_ = BatteryLevel::Critical;
    } else if (level_ == BatteryLevel::Critical && cell_mv < kRecoverCellMv) {
        // Stays critical until the battery has been charged a little.
    } else if (cell_mv < kLowCellMv) {
        level_ = BatteryLevel::Low;
    } else if (level_ != BatteryLevel::Ok && cell_mv < kRecoverCellMv) {
        level_ = BatteryLevel::Low;
    } else {
        level_ = BatteryLevel::Ok;
    }
}

}  // namespace sesame
