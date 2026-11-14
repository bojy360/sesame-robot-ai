// Host test for the battery estimator: percentages, low and critical levels,
// hysteresis and the loaded-voltage lock. Run with ./run.sh.
#include <cstdio>
#include <cstdlib>

#include "battery_estimator.hpp"
#include "ina226_sample.hpp"
#include <cassert>

using sesame::BatteryEstimator;
using sesame::BatteryLevel;
using sesame::ChargeState;
using sesame::PowerSample;

namespace {

int g_failures = 0;

void Expect(bool condition, const char* what, int line) {
    if (!condition) {
        std::printf("FAIL line %d: %s\n", line, what);
        ++g_failures;
    }
}
#define EXPECT(condition) Expect((condition), #condition, __LINE__)

PowerSample OnBattery(int mv, int ma = 0) {
    PowerSample sample;
    sample.battery = true;
    sample.battery_mv = static_cast<uint16_t>(mv);
    sample.battery_ma = static_cast<int16_t>(ma);
    return sample;
}

void Feed(BatteryEstimator& estimator, const PowerSample& sample, int count) {
    for (int i = 0; i < count; ++i) estimator.Update(sample);
}

void TestCurve() {
    EXPECT(sesame::CellPercent(3000) == 0);
    EXPECT(sesame::CellPercent(3300) == 0);
    EXPECT(sesame::CellPercent(3600) == 10);
    EXPECT(sesame::CellPercent(3830) == 50);
    EXPECT(sesame::CellPercent(4180) == 100);
    EXPECT(sesame::CellPercent(4300) == 100);
    // Halfway between 3.94 V (70 %) and 4.00 V (80 %).
    EXPECT(sesame::CellPercent(3970) == 75);
    int previous = -1;
    for (int mv = 3200; mv <= 4250; mv += 5) {
        const int percent = sesame::CellPercent(mv);
        EXPECT(percent >= previous);
        previous = percent;
    }
}

void TestFullAndEmpty() {
    BatteryEstimator full(2);
    full.Update(OnBattery(8360));
    EXPECT(full.percent() == 100);
    EXPECT(full.level() == BatteryLevel::Ok);

    BatteryEstimator half(2);
    half.Update(OnBattery(7660));
    EXPECT(half.percent() == 50);
    EXPECT(half.level() == BatteryLevel::Ok);

    BatteryEstimator low(2);
    low.Update(OnBattery(7100));  // 3.55 V per cell
    EXPECT(low.level() == BatteryLevel::Low);

    BatteryEstimator flat(2);
    flat.Update(OnBattery(6700));  // 3.35 V per cell
    EXPECT(flat.level() == BatteryLevel::Critical);
}

void TestLoadCorrection() {
    // 7.4 V at -2 A through 0.2 Ω is 7.8 V at rest: not low.
    BatteryEstimator walking(2);
    walking.Update(OnBattery(7400, -2000));
    EXPECT(walking.rested_mv() == 7800);
    EXPECT(walking.level() == BatteryLevel::Ok);
    // The same terminal voltage at rest is low.
    BatteryEstimator resting(2);
    resting.Update(OnBattery(7100, 0));
    EXPECT(resting.level() == BatteryLevel::Low);
}

void TestSagLock() {
    // Rested voltage fine, but under load the pack drops below 3.2 V/cell.
    BatteryEstimator estimator(2);
    Feed(estimator, OnBattery(7600), 5);
    const PowerSample sag = OnBattery(6300, -1500);
    estimator.Update(sag);
    estimator.Update(sag);
    EXPECT(estimator.level() != BatteryLevel::Critical);  // two readings: transient
    estimator.Update(sag);
    EXPECT(estimator.level() == BatteryLevel::Critical);
    // A single dip between normal readings never locks.
    BatteryEstimator spiky(2);
    for (int i = 0; i < 10; ++i) {
        spiky.Update(OnBattery(7600));
        spiky.Update(OnBattery(6300, -1500));
    }
    EXPECT(spiky.level() != BatteryLevel::Critical);
    // On USB power the battery voltage is not the robot's supply.
    BatteryEstimator plugged(2);
    PowerSample usb = OnBattery(6300, 0);
    usb.usb = true;
    Feed(plugged, OnBattery(7600), 3);
    Feed(plugged, usb, 5);
    // The filtered rest voltage (about 6.97 V) is low but not critical.
    EXPECT(plugged.level() == BatteryLevel::Low);
}

void TestHysteresis() {
    BatteryEstimator estimator(2);
    estimator.Update(OnBattery(6700));
    EXPECT(estimator.level() == BatteryLevel::Critical);
    // Recovering above the critical threshold is not enough.
    PowerSample charging = OnBattery(7200, 0);
    charging.usb = true;
    charging.charge = ChargeState::Fast;
    Feed(estimator, charging, 60);
    EXPECT(estimator.level() == BatteryLevel::Critical);
    // Above 3.65 V per cell it clears.
    charging.battery_mv = 7400;
    Feed(estimator, charging, 60);
    EXPECT(estimator.level() == BatteryLevel::Ok);
}

void TestNoBattery() {
    BatteryEstimator estimator(2);
    estimator.Update(OnBattery(6700));
    PowerSample none;
    none.usb = true;
    estimator.Update(none);
    EXPECT(estimator.level() == BatteryLevel::Ok);
    EXPECT(estimator.percent() == 0);
}

void TestDoneAndMonotonic() {
    BatteryEstimator estimator(2);
    PowerSample done = OnBattery(8300, 0);
    done.usb = true;
    done.charge = ChargeState::Done;
    estimator.Update(done);
    EXPECT(estimator.percent() == 100);

    BatteryEstimator draining(2);
    draining.Update(OnBattery(7660));  // 50 %
    const int start = draining.percent();
    draining.Update(OnBattery(7680));  // a little recovery after a walk
    EXPECT(draining.percent() == start);
}

void TestThreeCells() {
    BatteryEstimator estimator(3);
    estimator.Update(OnBattery(11490));  // 3.83 V per cell
    EXPECT(estimator.percent() == 50);
    EXPECT(estimator.level() == BatteryLevel::Ok);
}

}  // namespace

int main() {
    {
        sesame::PowerSample sample;
        uint16_t system = 0;
        assert(sesame::DecodeIna226Sample(5920, 12000, &sample, &system));
        assert(sample.battery_mv == 7400 && sample.battery_ma == -3000 && system == 7370);
        assert(sample.battery && !sample.usb && sample.charge == sesame::ChargeState::None);
        assert(sesame::DecodeIna226Sample(6720, 0, &sample, &system));
        assert(sample.battery_mv == 8400 && sample.battery_ma == 0 && system == 8400);
        assert(sesame::DecodeIna226Sample(5920, static_cast<uint16_t>(-400), &sample, &system));
        assert(sample.battery_ma == 100 && system == 7401);
        assert(!sesame::DecodeIna226Sample(65535, 0, &sample, &system));
        assert(!sesame::DecodeIna226Sample(0, 0, &sample, &system));
        assert(!sesame::DecodeIna226Sample(5920, 0x7FFF, &sample, &system));
        assert(!sesame::DecodeIna226Sample(5920, 0x8000, &sample, &system));
    }

    TestCurve();
    TestFullAndEmpty();
    TestLoadCorrection();
    TestSagLock();
    TestHysteresis();
    TestNoBattery();
    TestDoneAndMonotonic();
    TestThreeCells();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return EXIT_FAILURE;
    }
    std::puts("power_test: all passed");
    return EXIT_SUCCESS;
}
