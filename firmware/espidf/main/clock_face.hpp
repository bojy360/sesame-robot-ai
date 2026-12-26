#pragma once

#include <cstdint>

namespace sesame {

// Manages system wall-clock time (synced via BLE `time.sync` or Wi-Fi SNTP)
// and renders the 240x240 "Style A" cute desk-clock face (mini blinking eyes
// above large glowing HH:MM digits, date/weekday, and a smooth seconds bar).
class ClockFace {
public:
    static constexpr int kScreen = 240;

    // Loads saved timezone offset from NVS (default UTC+8).
    static void InitTimeZone();
    // Sets system wall clock (UTC seconds) and local timezone offset (seconds).
    static void SyncTime(int64_t unix_sec, int32_t tz_offset_sec);
    // Returns true once system time has been synced (via BLE or SNTP).
    static bool IsTimeValid();
    static int32_t TimeZoneOffsetSec();

    void Reset();
    void Step(float dt);
    void Render(int x0, int y0, int x1, int y1, uint16_t* out) const;

private:
    float time_ = 0;
    float blink_ = 1.0f;
    float blink_clock_ = 0;
    float next_blink_ = 2.5f;
    bool blinking_ = false;
    float gaze_x_ = 0;
    float gaze_target_x_ = 0;
    float next_gaze_ = 2.0f;

    // Cached wall-clock fields updated each Step() for fast per-pixel Render().
    bool valid_ = false;
    int hour_ = 0;
    int minute_ = 0;
    int second_ = 0;
    int month_ = 1;
    int day_ = 1;
    int wday_ = 0;
    float subsec_ = 0;
    float colon_alpha_ = 1.0f;
};

}  // namespace sesame
