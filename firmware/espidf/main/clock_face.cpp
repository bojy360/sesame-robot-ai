#include "clock_face.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <sys/time.h>

extern "C" {
#include "esp_log.h"
#include "esp_random.h"
#include "nvs.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_clock";
constexpr char kNvsNamespace[] = "sesame_face";
constexpr char kNvsTzKey[] = "tz_sec";
constexpr int64_t kMinValidUnixSec = 1700000000;  // 2023-11-14
constexpr int32_t kDefaultTzOffsetSec = 8 * 3600;  // UTC+8

std::atomic<int32_t> g_tz_offset_sec{kDefaultTzOffsetSec};

inline uint16_t ToRgb565Be(float r, float g, float b) {
    const uint16_t r5 = static_cast<uint16_t>(std::clamp(r, 0.0f, 255.0f)) >> 3;
    const uint16_t g6 = static_cast<uint16_t>(std::clamp(g, 0.0f, 255.0f)) >> 2;
    const uint16_t b5 = static_cast<uint16_t>(std::clamp(b, 0.0f, 255.0f)) >> 3;
    const uint16_t v = static_cast<uint16_t>((r5 << 11) | (g6 << 5) | b5);
    return static_cast<uint16_t>((v >> 8) | (v << 8));
}

inline float Smoothstep(float edge0, float edge1, float x) {
    const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

inline float SdRoundBox(float px, float py, float bx, float by, float r) {
    const float qx = std::fabs(px) - bx + r;
    const float qy = std::fabs(py) - by + r;
    const float ox = std::max(qx, 0.0f);
    const float oy = std::max(qy, 0.0f);
    return std::sqrt(ox * ox + oy * oy) + std::min(std::max(qx, qy), 0.0f) - r;
}

inline float SdSegment(float px, float py, float ax, float ay, float bx, float by) {
    const float pax = px - ax;
    const float pay = py - ay;
    const float bax = bx - ax;
    const float bay = by - ay;
    const float denom = bax * bax + bay * bay;
    const float h = denom > 1e-5f ? std::clamp((pax * bax + pay * bay) / denom, 0.0f, 1.0f) : 0.0f;
    const float dx = pax - bax * h;
    const float dy = pay - bay * h;
    return std::sqrt(dx * dx + dy * dy);
}

// 7-segment bitmask: bit 0=top, 1=top-right, 2=bot-right, 3=bottom,
// 4=bot-left, 5=top-left, 6=middle.
constexpr uint8_t kDigitSegs[11] = {
    0b0111111,  // 0
    0b0000110,  // 1
    0b1011011,  // 2
    0b1001111,  // 3
    0b1100110,  // 4
    0b1101101,  // 5
    0b1111101,  // 6
    0b0000111,  // 7
    0b1111111,  // 8
    0b1101111,  // 9
    0b1000000,  // 10 = '-'
};

// Returns signed distance to a rounded 7-segment digit centered at (cx, cy).
float SdDigit(int digit, float x, float y, float cx, float cy) {
    const uint8_t mask = (digit >= 0 && digit <= 10) ? kDigitSegs[digit] : 0;
    const float lx = x - cx;
    const float ly = y - cy;
    constexpr float kHalfW = 15.0f;
    constexpr float kHalfH = 29.0f;
    constexpr float kGap = 4.2f;
    constexpr float kRadius = 4.0f;
    float d = 1e6f;
    if (mask & (1 << 0)) d = std::min(d, SdSegment(lx, ly, -kHalfW + kGap, -kHalfH, kHalfW - kGap, -kHalfH));
    if (mask & (1 << 1)) d = std::min(d, SdSegment(lx, ly, kHalfW, -kHalfH + kGap, kHalfW, -kGap));
    if (mask & (1 << 2)) d = std::min(d, SdSegment(lx, ly, kHalfW, kGap, kHalfW, kHalfH - kGap));
    if (mask & (1 << 3)) d = std::min(d, SdSegment(lx, ly, -kHalfW + kGap, kHalfH, kHalfW - kGap, kHalfH));
    if (mask & (1 << 4)) d = std::min(d, SdSegment(lx, ly, -kHalfW, kGap, -kHalfW, kHalfH - kGap));
    if (mask & (1 << 5)) d = std::min(d, SdSegment(lx, ly, -kHalfW, -kHalfH + kGap, -kHalfW, -kGap));
    if (mask & (1 << 6)) d = std::min(d, SdSegment(lx, ly, -kHalfW + kGap, 0.0f, kHalfW - kGap, 0.0f));
    return d - kRadius;
}

// Compact 5x7 uppercase/digit bitmap font for the date & weekday line.
struct Glyph5x7 {
    char ch;
    uint8_t rows[7];
};

constexpr Glyph5x7 kFont5x7[] = {
    {'0', {0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E}},
    {'1', {0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E}},
    {'2', {0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F}},
    {'3', {0x0E, 0x11, 0x01, 0x06, 0x01, 0x11, 0x0E}},
    {'4', {0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02}},
    {'5', {0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E}},
    {'6', {0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E}},
    {'7', {0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08}},
    {'8', {0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E}},
    {'9', {0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C}},
    {'/', {0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10}},
    {'-', {0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00}},
    {'A', {0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11}},
    {'C', {0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E}},
    {'D', {0x1E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1E}},
    {'E', {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F}},
    {'F', {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10}},
    {'H', {0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11}},
    {'I', {0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E}},
    {'M', {0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11}},
    {'N', {0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11}},
    {'O', {0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E}},
    {'R', {0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11}},
    {'S', {0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E}},
    {'T', {0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04}},
    {'U', {0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E}},
    {'W', {0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11}},
    {'Y', {0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04}},
};

bool SampleFont5x7(char ch, int gx, int gy) {
    if (ch == ' ' || gx < 0 || gx >= 5 || gy < 0 || gy >= 7) return false;
    for (const auto& g : kFont5x7) {
        if (g.ch == ch) return ((g.rows[gy] >> (4 - gx)) & 1) != 0;
    }
    return false;
}

constexpr const char* kWeekdays[7] = {"SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"};

}  // namespace

void ClockFace::InitTimeZone() {
    nvs_handle_t nvs;
    if (nvs_open(kNvsNamespace, NVS_READONLY, &nvs) == ESP_OK) {
        int32_t saved = kDefaultTzOffsetSec;
        if (nvs_get_i32(nvs, kNvsTzKey, &saved) == ESP_OK &&
            saved >= -12 * 3600 && saved <= 14 * 3600) {
            g_tz_offset_sec.store(saved);
        }
        nvs_close(nvs);
    }
}

void ClockFace::SyncTime(int64_t unix_sec, int32_t tz_offset_sec) {
    if (unix_sec >= kMinValidUnixSec) {
        struct timeval tv = {
            .tv_sec = static_cast<time_t>(unix_sec),
            .tv_usec = 0,
        };
        settimeofday(&tv, nullptr);
    }
    if (tz_offset_sec >= -12 * 3600 && tz_offset_sec <= 14 * 3600) {
        if (g_tz_offset_sec.exchange(tz_offset_sec) != tz_offset_sec) {
            nvs_handle_t nvs;
            if (nvs_open(kNvsNamespace, NVS_READWRITE, &nvs) == ESP_OK) {
                if (nvs_set_i32(nvs, kNvsTzKey, tz_offset_sec) == ESP_OK) nvs_commit(nvs);
                nvs_close(nvs);
            }
        }
    }
    ESP_LOGI(kLogTag, "time synced: ts=%lld tz=%ld", static_cast<long long>(unix_sec),
             static_cast<long>(tz_offset_sec));
}

bool ClockFace::IsTimeValid() {
    return time(nullptr) >= kMinValidUnixSec;
}

int32_t ClockFace::TimeZoneOffsetSec() {
    return g_tz_offset_sec.load();
}

void ClockFace::Reset() {
    time_ = 0;
    blink_ = 1.0f;
    blink_clock_ = 0;
    next_blink_ = 2.5f;
    blinking_ = false;
    gaze_x_ = 0;
    gaze_target_x_ = 0;
    next_gaze_ = 2.0f;
}

void ClockFace::Step(float dt) {
    time_ += dt;

    // Gentle natural blink for the mini eyes.
    if (blinking_) {
        blink_clock_ += dt;
        constexpr float kClose = 0.08f;
        constexpr float kHold = 0.03f;
        constexpr float kOpen = 0.11f;
        if (blink_clock_ < kClose) {
            blink_ = 1.0f - Smoothstep(0.0f, kClose, blink_clock_);
        } else if (blink_clock_ < kClose + kHold) {
            blink_ = 0.0f;
        } else if (blink_clock_ < kClose + kHold + kOpen) {
            blink_ = Smoothstep(kClose + kHold, kClose + kHold + kOpen, blink_clock_);
        } else {
            blink_ = 1.0f;
            blinking_ = false;
            next_blink_ = 2.6f + (esp_random() % 3200) / 1000.0f;
        }
    } else {
        next_blink_ -= dt;
        if (next_blink_ <= 0.0f) {
            blinking_ = true;
            blink_clock_ = 0.0f;
        }
    }

    // Subtle horizontal gaze drift for liveliness.
    next_gaze_ -= dt;
    if (next_gaze_ <= 0.0f) {
        const float r = (static_cast<int>(esp_random() % 201) - 100) / 100.0f;
        gaze_target_x_ = r * 5.0f;
        next_gaze_ = 2.2f + (esp_random() % 3000) / 1000.0f;
    }
    gaze_x_ += (gaze_target_x_ - gaze_x_) * std::min(1.0f, dt * 5.0f);

    struct timeval tv = {};
    gettimeofday(&tv, nullptr);
    valid_ = tv.tv_sec >= kMinValidUnixSec;
    subsec_ = tv.tv_usec / 1000000.0f;
    if (valid_) {
        const time_t local_sec = tv.tv_sec + g_tz_offset_sec.load();
        struct tm tm_buf = {};
        gmtime_r(&local_sec, &tm_buf);
        hour_ = tm_buf.tm_hour;
        minute_ = tm_buf.tm_min;
        second_ = tm_buf.tm_sec;
        month_ = tm_buf.tm_mon + 1;
        day_ = tm_buf.tm_mday;
        wday_ = std::clamp(tm_buf.tm_wday, 0, 6);
    }
    // Softly breathing colon synced to wall-clock seconds.
    const float phase = valid_ ? (second_ + subsec_) : time_;
    colon_alpha_ = 0.35f + 0.65f * (0.5f + 0.5f * std::cos(phase * 3.14159265f * 2.0f));
}

void ClockFace::Render(int x0, int y0, int x1, int y1, uint16_t* out) const {
    const int width = x1 - x0 + 1;

    // Digits to draw: H1 H2 : M1 M2 (or - - : - - when unsynced).
    const int digits[4] = {
        valid_ ? (hour_ / 10) : 10,
        valid_ ? (hour_ % 10) : 10,
        valid_ ? (minute_ / 10) : 10,
        valid_ ? (minute_ % 10) : 10,
    };
    constexpr float kDigitCx[4] = {42.0f, 88.0f, 152.0f, 198.0f};
    constexpr float kDigitCy = 128.0f;

    // Date string: "MM/DD  WED" or "SYNC TIME".
    char label[16];
    int label_len = 0;
    if (valid_) {
        label_len = snprintf(label, sizeof(label), "%02d/%02d  %s", month_, day_, kWeekdays[wday_]);
    } else {
        label_len = snprintf(label, sizeof(label), "SYNC TIME");
    }
    constexpr int kFontScale = 2;
    constexpr int kCharAdvance = 6 * kFontScale;  // 5px glyph + 1px space
    const int label_width = label_len * kCharAdvance - kFontScale;
    const int label_x0 = (kScreen - label_width) / 2;
    constexpr int kLabelY0 = 180;

    // Mini eyes geometry (Style A).
    const float eye_half_w = 15.0f;
    const float eye_half_h = std::max(2.2f, 17.0f * blink_);
    const float eye_r = std::min(eye_half_w, eye_half_h) * 0.65f;
    const float eye_cy = 48.0f;
    const float eye_lx = 90.0f + gaze_x_;
    const float eye_rx = 150.0f + gaze_x_;

    // Bottom seconds progress bar geometry.
    constexpr float kBarX0 = 36.0f;
    constexpr float kBarX1 = 204.0f;
    constexpr float kBarCy = 216.0f;
    const float sec_frac = valid_ ? ((second_ + subsec_) / 60.0f) : 0.0f;
    const float bar_fill_x = kBarX0 + (kBarX1 - kBarX0) * sec_frac;

    for (int y = y0; y <= y1; ++y) {
        const float fy = static_cast<float>(y);
        // Subtle midnight-blue vertical gradient background.
        const float bg_t = fy / 239.0f;
        const float bg_r = 7.0f * (1.0f - bg_t) + 2.0f * bg_t;
        const float bg_g = 11.0f * (1.0f - bg_t) + 4.0f * bg_t;
        const float bg_b = 24.0f * (1.0f - bg_t) + 10.0f * bg_t;

        const bool in_eye_band = (y >= 24 && y <= 72);
        const bool in_digit_band = (y >= 88 && y <= 168);
        const bool in_label_band = (y >= kLabelY0 && y < kLabelY0 + 7 * kFontScale);
        const bool in_bar_band = (y >= 211 && y <= 221);

        uint16_t* row = out + (y - y0) * width;
        for (int x = x0; x <= x1; ++x) {
            const float fx = static_cast<float>(x);
            float r = bg_r;
            float g = bg_g;
            float b = bg_b;

            if (in_eye_band) {
                const float dl = SdRoundBox(fx - eye_lx, fy - eye_cy, eye_half_w, eye_half_h, eye_r);
                const float dr = SdRoundBox(fx - eye_rx, fy - eye_cy, eye_half_w, eye_half_h, eye_r);
                const float d = std::min(dl, dr);
                if (d < 8.0f) {
                    const float grad = std::clamp((fy - (eye_cy - 17.0f)) / 34.0f, 0.0f, 1.0f);
                    const float er = 90.0f * (1.0f - grad) + 28.0f * grad;
                    const float eg = 240.0f * (1.0f - grad) + 140.0f * grad;
                    const float eb = 255.0f;
                    if (d <= 0.7f) {
                        const float cov = Smoothstep(0.7f, -0.7f, d);
                        r = r * (1.0f - cov) + er * cov;
                        g = g * (1.0f - cov) + eg * cov;
                        b = b * (1.0f - cov) + eb * cov;
                        // Cute tiny specular highlight on open eyes.
                        if (blink_ > 0.5f) {
                            const float hl = std::hypot(fx - (eye_lx - 4.5f), fy - (eye_cy - 5.5f));
                            const float hr = std::hypot(fx - (eye_rx - 4.5f), fy - (eye_cy - 5.5f));
                            const float hd = std::min(hl, hr);
                            if (hd < 3.4f) {
                                const float hc = Smoothstep(3.4f, 1.8f, hd) * 0.85f * cov;
                                r = r * (1.0f - hc) + 255.0f * hc;
                                g = g * (1.0f - hc) + 255.0f * hc;
                                b = b * (1.0f - hc) + 255.0f * hc;
                            }
                        }
                    } else {
                        const float glow = std::exp(-d * 0.35f) * 0.38f;
                        r += er * glow;
                        g += eg * glow;
                        b += eb * glow;
                    }
                }
            } else if (in_digit_band) {
                float d = 1e6f;
                if (x < 68) {
                    d = SdDigit(digits[0], fx, fy, kDigitCx[0], kDigitCy);
                } else if (x < 114) {
                    d = SdDigit(digits[1], fx, fy, kDigitCx[1], kDigitCy);
                } else if (x < 128) {
                    // Colon dots at x=120, y=114 and y=142.
                    const float c1 = std::hypot(fx - 120.0f, fy - 114.0f) - 4.0f;
                    const float c2 = std::hypot(fx - 120.0f, fy - 142.0f) - 4.0f;
                    const float cd = std::min(c1, c2);
                    if (cd < 8.0f) {
                        const float cov = cd <= 0.7f
                                              ? Smoothstep(0.7f, -0.7f, cd) * colon_alpha_
                                              : std::exp(-cd * 0.4f) * 0.35f * colon_alpha_;
                        r += (130.0f - r) * cov;
                        g += (245.0f - g) * cov;
                        b += (255.0f - b) * cov;
                    }
                } else if (x < 176) {
                    d = SdDigit(digits[2], fx, fy, kDigitCx[2], kDigitCy);
                } else {
                    d = SdDigit(digits[3], fx, fy, kDigitCx[3], kDigitCy);
                }
                if (d < 8.0f) {
                    // Bright icy-white to soft cyan vertical gradient on digits.
                    const float grad = std::clamp((fy - 95.0f) / 66.0f, 0.0f, 1.0f);
                    const float dr = 242.0f * (1.0f - grad) + 150.0f * grad;
                    const float dg = 252.0f * (1.0f - grad) + 232.0f * grad;
                    const float db = 255.0f;
                    if (d <= 0.7f) {
                        const float cov = Smoothstep(0.7f, -0.7f, d);
                        r = r * (1.0f - cov) + dr * cov;
                        g = g * (1.0f - cov) + dg * cov;
                        b = b * (1.0f - cov) + db * cov;
                    } else {
                        const float glow = std::exp(-d * 0.42f) * 0.30f;
                        r += 90.0f * glow;
                        g += 220.0f * glow;
                        b += 255.0f * glow;
                    }
                }
            } else if (in_label_band) {
                const int lx = x - label_x0;
                if (lx >= 0 && lx < label_width) {
                    const int idx = lx / kCharAdvance;
                    const int cx_in = lx % kCharAdvance;
                    if (idx < label_len && cx_in < 5 * kFontScale) {
                        const int gx = cx_in / kFontScale;
                        const int gy = (y - kLabelY0) / kFontScale;
                        if (SampleFont5x7(label[idx], gx, gy)) {
                            r = valid_ ? 140.0f : 110.0f;
                            g = valid_ ? 195.0f : 140.0f;
                            b = valid_ ? 245.0f : 185.0f;
                        }
                    }
                }
            } else if (in_bar_band && x >= 34 && x <= 206) {
                const float track_d = SdRoundBox(fx - 120.0f, fy - kBarCy, 84.0f, 2.6f, 2.6f);
                if (track_d <= 0.7f) {
                    const float cov = Smoothstep(0.7f, -0.7f, track_d);
                    if (valid_ && fx <= bar_fill_x) {
                        r = r * (1.0f - cov) + 80.0f * cov;
                        g = g * (1.0f - cov) + 225.0f * cov;
                        b = b * (1.0f - cov) + 255.0f * cov;
                    } else {
                        r = r * (1.0f - cov) + 24.0f * cov;
                        g = g * (1.0f - cov) + 36.0f * cov;
                        b = b * (1.0f - cov) + 58.0f * cov;
                    }
                }
            }

            row[x - x0] = ToRgb565Be(r, g, b);
        }
    }
}

}  // namespace sesame
