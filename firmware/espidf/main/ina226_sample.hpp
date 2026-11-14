#pragma once
#include "battery_estimator.hpp"

namespace sesame {
// V4.1 wiring: IN+ is switched battery, IN- is VSYS, VBUS is IN+.
// INA226 bus LSB=1.25mV; shunt LSB=2.5uV; R24=10mOhm.
inline bool DecodeIna226Sample(uint16_t bus, uint16_t shunt, PowerSample* sample,
                              uint16_t* system_mv) {
    const int raw = shunt < 0x8000 ? static_cast<int>(shunt) : static_cast<int>(shunt) - 65536;
    const uint32_t mv = static_cast<uint32_t>(bus) * 5 / 4;
    if (raw == 32767 || raw == -32768 || mv < 4000 || mv > 9200) return false;
    *sample = {};
    sample->battery = true;
    sample->battery_mv = static_cast<uint16_t>(mv);
    sample->battery_ma = static_cast<int16_t>(-raw / 4); // discharge negative
    sample->usb = false; // USB power absent; cable presence is not measured.
    sample->charge = ChargeState::None;
    *system_mv = static_cast<uint16_t>(static_cast<int>(mv) - raw / 400);
    return true;
}
} // namespace sesame
