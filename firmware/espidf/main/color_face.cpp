#include "color_face.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <strings.h>

namespace sesame::colorface {
namespace {

constexpr float kPi = 3.14159265f;
constexpr float kTau = 2 * kPi;
// Default eye centres: kScreen / 2 +- kEyeSpacing.
constexpr float kCentre = kScreen / 2.0f;
constexpr float kEyeSpacing = 50;
constexpr float kGlow = 14;  // halo width around the eyes, px
constexpr int kMargin = static_cast<int>(kGlow) + 3;

// Procedural motion, combined freely per look.
enum Motion : uint16_t {
    kBlink = 1 << 0,      // random blinks
    kSaccade = 1 << 1,    // glances around
    kBreathe = 1 << 2,    // slow size pulse
    kBob = 1 << 3,        // walking bob
    kBounce = 1 << 4,     // dance hops
    kShake = 1 << 5,      // fast side to side
    kJitter = 1 << 6,     // trembling
    kSway = 1 << 7,       // slow side to side
    kPulse = 1 << 8,      // heartbeat
    kRainbow = 1 << 9,    // colour cycle
    kSquash = 1 << 10,    // push-up squash
    kSlowBlink = 1 << 11, // drowsy blinks
    kChase = 1 << 12,     // eyes smoothly track a flying glowing star
};

// Decorations; the bit index is the slot in Animator::extras_.
enum Extra : uint16_t {
    kBlush = 1 << 0,
    kTear = 1 << 1,
    kZzz = 1 << 2,
    kSweat = 1 << 3,
    kSparkle = 1 << 4,
    kMouth = 1 << 5,    // talking
    kOMouth = 1 << 6,   // surprised "o"
    kDots = 1 << 7,     // thinking "..."
    kOrbit = 1 << 8,    // brainstorm
    kBubbles = 1 << 9,
    kFirefly = 1 << 10, // glowing star gliding across the screen
};

}  // namespace

struct Look {
    const char* name;
    EyeShape shape;
    EyeSpec left, right;
    uint32_t top, bottom;  // eye gradient, RGB888
    uint16_t motion, extras;
    float gaze_x, gaze_y;  // fixed look direction, px
    float speed;           // motion rate
    bool highlight;        // glossy spots in round eyes
};

namespace {

constexpr EyeSpec E(float w, float h, float radius, float lid_top = 0, float lid_slope = 0,
                    float lid_bottom = 0, float dx = 0, float dy = 0) {
    return {w, h, radius, lid_top, lid_slope, lid_bottom, dx, dy};
}

constexpr Look L(const char* name, EyeShape shape, EyeSpec left, EyeSpec right, uint32_t top,
                 uint32_t bottom, uint16_t motion, uint16_t extras = 0, float gaze_x = 0,
                 float gaze_y = 0, float speed = 1, bool highlight = false) {
    return {name, shape, left, right, top, bottom, motion, extras, gaze_x, gaze_y, speed,
            highlight};
}

// The same look with a talking mouth.
constexpr Look Talk(Look look, const char* name) {
    look.name = name;
    look.extras = static_cast<uint16_t>((look.extras | kMouth) & ~kOMouth);
    return look;
}

using S = EyeShape;

constexpr EyeSpec kEye = E(62, 78, 0.34f);
constexpr uint32_t kCyanTop = 0x5AF0FF, kCyanBottom = 0x1C8CFF;

constexpr Look kIdle = L("idle", S::Round, kEye, kEye, kCyanTop, kCyanBottom,
                         kBlink | kSaccade | kBreathe);
constexpr Look kHappy = L("happy", S::Round, E(64, 74, 0.38f, 0, 0, 0.55f),
                          E(64, 74, 0.38f, 0, 0, 0.55f), 0xFFF07A, 0xFFAA1E,
                          kBob | kBlink, kBlush, 0, -2, 0.45f);
constexpr Look kSad = L("sad", S::Round, E(60, 66, 0.34f, 0.3f, -0.45f, 0, 0, 8),
                        E(60, 66, 0.34f, 0.3f, -0.45f, 0, 0, 8), 0x8CB8FF, 0x3A5BFF, kBlink,
                        kTear, 0, 6, 1);
constexpr Look kAngry = L("angry", S::Round, E(62, 64, 0.3f, 0.34f, 0.55f),
                          E(62, 64, 0.3f, 0.34f, 0.55f), 0xFF6A50, 0xD81E1E, kJitter | kBlink);
constexpr Look kSurprised = L("surprised", S::Round, E(72, 86, 0.5f), E(72, 86, 0.5f), 0xF2FDFF,
                              0x7FD6FF, kBlink, kOMouth, 0, -4, 1, true);
constexpr Look kSleepy = L("sleepy", S::Round, E(62, 70, 0.34f, 0.55f, -0.1f),
                           E(62, 70, 0.34f, 0.55f, -0.1f), 0x8FA6FF, 0x4A5CC8,
                           kSlowBlink | kBreathe, kZzz, 0, 6, 0.6f);
constexpr Look kLove = L("love", S::Heart, E(68, 62, 0), E(68, 62, 0), 0xFF8CC0, 0xFF2E72,
                         kPulse, kBlush | kSparkle);
constexpr Look kExcited = L("excited", S::Star, E(74, 74, 0), E(74, 74, 0), 0xFFE066, 0xFF7A00,
                            kBounce, kSparkle, 0, 0, 1.3f);
constexpr Look kConfused = L("confused", S::Round, E(60, 80, 0.34f),
                             E(54, 56, 0.34f, 0.2f, -0.3f, 0, 0, -6), 0xC4AEFF, 0x7656FF,
                             kBlink | kSaccade, kSweat);
constexpr Look kThinking = L("thinking", S::Round, E(60, 72, 0.34f, 0.22f, -0.15f),
                             E(60, 72, 0.34f, 0.22f, -0.15f), 0x7CF5D8, 0x18A99A, kBlink, kDots,
                             14, -12);

constexpr Look kLooks[] = {
    kIdle,
    kHappy,
    Talk(kHappy, "talk_happy"),
    kSad,
    Talk(kSad, "talk_sad"),
    kAngry,
    Talk(kAngry, "talk_angry"),
    kSurprised,
    Talk(kSurprised, "talk_surprised"),
    kSleepy,
    Talk(kSleepy, "talk_sleepy"),
    kLove,
    Talk(kLove, "talk_love"),
    kExcited,
    Talk(kExcited, "talk_excited"),
    kConfused,
    Talk(kConfused, "talk_confused"),
    kThinking,
    Talk(kThinking, "talk_thinking"),
    L("brainstorm", S::Round, E(60, 72, 0.34f, 0.22f, -0.15f), E(60, 72, 0.34f, 0.22f, -0.15f),
      0x7CF5D8, 0x18A99A, kBlink, kOrbit, 10, -10),
    L("cute", S::Round, E(72, 86, 0.42f), E(72, 86, 0.42f), 0x9CF6FF, 0x40A8FF,
      kBlink | kSaccade | kBreathe, kBlush | kSparkle, 0, 0, 1, true),
    L("rest", S::ArcDown, E(58, 40, 0), E(58, 40, 0), 0x7C93FF, 0x3E52BE, kBreathe, kZzz, 0, 6,
      0.6f),
    L("walk", S::Round, E(62, 74, 0.34f, 0.12f), E(62, 74, 0.34f, 0.12f), kCyanTop, kCyanBottom,
      kBob | kBlink),
    L("swim", S::Round, E(60, 70, 0.4f), E(60, 70, 0.4f), 0x6AF7EA, 0x1E7DFF,
      kSway | kBob | kBlink, kBubbles, 0, 0, 0.7f),
    L("dance", S::ArcUp, E(64, 50, 0), E(64, 50, 0), 0xFF6AD5, 0x7A5CFF, kBounce | kRainbow,
      kSparkle),
    L("wave", S::Round, E(62, 76, 0.36f), E(64, 74, 0.38f, 0, 0, 0.6f), 0xFFF07A, 0xFFAA1E, kBob,
      kBlush, 0, 0, 0.6f),
    L("point", S::Round, E(58, 74, 0.34f, 0.1f), E(58, 74, 0.34f, 0.1f), kCyanTop, kCyanBottom,
      kBlink, 0, 24, -2),
    L("pushup", S::Round, E(66, 52, 0.3f, 0.25f, 0.35f), E(66, 52, 0.3f, 0.25f, 0.35f), 0xFFC14D,
      0xFF6A13, kSquash | kBlink),
    L("freaky", S::Round, E(78, 92, 0.5f), E(40, 48, 0.5f, 0, 0, 0, 0, -6), 0xD6FF4A, 0x5FC800,
      kJitter | kSaccade, 0, 0, 0, 1.4f),
    L("bow", S::ArcUp, E(58, 40, 0), E(58, 40, 0), 0xFFF07A, 0xFFAA1E, kBob, kBlush, 0, 14, 0.4f),
    L("worm", S::Round, E(54, 66, 0.5f), E(54, 66, 0.5f), 0xF09CFF, 0x9B4BE0, kSway | kBlink, 0,
      0, 0, 1.3f),
    L("shake", S::Round, E(50, 50, 0.5f), E(50, 50, 0.5f), 0xF2FDFF, 0x88D8FF, kShake, kSweat),
    L("shrug", S::Round, E(60, 70, 0.34f, 0.28f, -0.2f), kEye, 0xC4AEFF, 0x7656FF, kBlink, kSweat,
      0, -6),
    L("dead", S::Cross, E(58, 58, 0), E(58, 58, 0), 0xD2D9E2, 0x7C8796, 0),
    L("crab", S::Round, E(70, 44, 0.45f), E(70, 44, 0.45f), 0xFF9566, 0xFF3A2A, kSway | kBlink, 0,
      0, 0, 2.2f),
    L("chase", S::Round, kEye, kEye, kCyanTop, kCyanBottom, kBlink | kChase, kFirefly),
};

float Clamp01(float v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }
float Smooth(float v) {
    v = Clamp01(v);
    return v * v * (3 - 2 * v);
}
float Length(float x, float y) { return sqrtf(x * x + y * y); }
float Approach(float current, float target, float k) { return current + (target - current) * k; }

Rgb FromHex(uint32_t rgb) {
    return {static_cast<float>((rgb >> 16) & 0xff), static_cast<float>((rgb >> 8) & 0xff),
            static_cast<float>(rgb & 0xff)};
}
Rgb Mix(const Rgb& a, const Rgb& b, float t) {
    return {a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t};
}
Rgb Hsv(float h, float s, float v) {
    h = (h - floorf(h)) * 6;
    const int i = static_cast<int>(h);
    const float f = h - i;
    const float p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    float r, g, b;
    switch (i % 6) {
        case 0: r = v, g = t, b = p; break;
        case 1: r = q, g = v, b = p; break;
        case 2: r = p, g = v, b = t; break;
        case 3: r = p, g = q, b = v; break;
        case 4: r = t, g = p, b = v; break;
        default: r = v, g = p, b = q; break;
    }
    return {r * 255, g * 255, b * 255};
}

// Signed distances (negative inside), after Inigo Quilez's 2D SDFs. The
// heart and star use y-up coordinates.
float SdSegment(float px, float py, float ax, float ay, float bx, float by) {
    const float pax = px - ax, pay = py - ay, bax = bx - ax, bay = by - ay;
    const float h = Clamp01((pax * bax + pay * bay) / (bax * bax + bay * bay));
    return Length(pax - bax * h, pay - bay * h);
}

float SdHeart(float x, float y) {
    x = fabsf(x);
    if (y + x > 1) return Length(x - 0.25f, y - 0.75f) - 0.35355339f;
    const float m = 0.5f * std::max(x + y, 0.0f);
    const float d = std::min((x * x) + (y - 1) * (y - 1), (x - m) * (x - m) + (y - m) * (y - m));
    return sqrtf(d) * (x - y > 0 ? 1.0f : -1.0f);
}

float SdStar5(float x, float y, float r, float rf) {
    constexpr float k1x = 0.809016994f, k1y = -0.587785252f;
    constexpr float k2x = -k1x, k2y = k1y;
    x = fabsf(x);
    float d1 = std::max(k1x * x + k1y * y, 0.0f);
    x -= 2 * d1 * k1x;
    y -= 2 * d1 * k1y;
    float d2 = std::max(k2x * x + k2y * y, 0.0f);
    x -= 2 * d2 * k2x;
    y -= 2 * d2 * k2y;
    x = fabsf(x);
    y -= r;
    const float bax = rf * -k1y, bay = rf * k1x - 1;
    const float h = std::clamp((x * bax + y * bay) / (bax * bax + bay * bay), 0.0f, r);
    const float side = y * bax - x * bay;
    return Length(x - bax * h, y - bay * h) * (side > 0 ? 1.0f : -1.0f);
}

// Tear drop pointing up: a circle of radius r1 at the origin tapering to r2
// at height h (y-up).
float SdDrop(float x, float y, float r1, float r2, float h) {
    x = fabsf(x);
    const float b = (r1 - r2) / h;
    const float a = sqrtf(1 - b * b);
    const float k = -b * x + a * y;
    if (k < 0) return Length(x, y) - r1;
    if (k > a * h) return Length(x, y - h) - r2;
    return a * x + b * y - r1;
}

float SdRhombus(float x, float y, float bx, float by) {
    x = fabsf(x);
    y = fabsf(y);
    const float h = std::clamp(((bx - 2 * x) * bx - (by - 2 * y) * by) / (bx * bx + by * by),
                               -1.0f, 1.0f);
    const float d = Length(x - 0.5f * bx * (1 - h), y - 0.5f * by * (1 + h));
    return d * (x * by + y * bx - bx * by > 0 ? 1.0f : -1.0f);
}

float SdRoundBox(float x, float y, float hw, float hh, float r) {
    const float qx = fabsf(x) - hw + r, qy = fabsf(y) - hh + r;
    return Length(std::max(qx, 0.0f), std::max(qy, 0.0f)) + std::min(std::max(qx, qy), 0.0f) - r;
}

float Heartbeat(float t) {
    const float p = t - floorf(t);
    auto bump = [p](float at) {
        const float d = (p - at) / 0.06f;
        return expf(-d * d);
    };
    return bump(0.08f) + 0.6f * bump(0.3f);
}

Rect BoxAround(float cx, float cy, float hw, float hh) {
    return {static_cast<int>(floorf(cx - hw)) - 1, static_cast<int>(floorf(cy - hh)) - 1,
            static_cast<int>(ceilf(cx + hw)) + 1, static_cast<int>(ceilf(cy + hh)) + 1};
}

bool Contains(const Rect& r, int x, int y) {
    return x >= r.x0 && x <= r.x1 && y >= r.y0 && y <= r.y1;
}

const Rgb kBackgroundTop = {9, 13, 26};
const Rgb kBackgroundBottom = {2, 4, 10};

Rgb Background(int y) { return Mix(kBackgroundTop, kBackgroundBottom, y / float(kScreen - 1)); }

// 4x4 ordered dither so glows and gradients do not band in RGB565.
constexpr uint8_t kBayer[4][4] = {{0, 8, 2, 10}, {12, 4, 14, 6}, {3, 11, 1, 9}, {15, 7, 13, 5}};

uint16_t Pack(const Rgb& c, int x, int y) {
    const float t = kBayer[y & 3][x & 3] / 16.0f - 0.47f;
    auto channel = [t](float v, float step, int shift) {
        const int i = static_cast<int>(v + t * step);
        return std::clamp(i, 0, 255) >> shift;
    };
    const uint16_t rgb565 = static_cast<uint16_t>((channel(c.r, 8, 3) << 11) |
                                                  (channel(c.g, 4, 2) << 5) | channel(c.b, 8, 3));
    return static_cast<uint16_t>((rgb565 >> 8) | (rgb565 << 8));
}

}  // namespace

Rect Union(const Rect& a, const Rect& b) {
    if (a.empty()) return b;
    if (b.empty()) return a;
    return {std::min(a.x0, b.x0), std::min(a.y0, b.y0), std::max(a.x1, b.x1),
            std::max(a.y1, b.y1)};
}

const Look* FindLook(const char* name) {
    if (name == nullptr) return nullptr;
    for (const Look& look : kLooks) {
        if (strcasecmp(name, look.name) == 0) return &look;
    }
    // Internal blink frame of the classic idle face.
    if (strcasecmp(name, "idle_blink") == 0) return &kLooks[0];
    return nullptr;
}

const char* LookName(const Look* look) { return look == nullptr ? "" : look->name; }
size_t LookCount() { return sizeof(kLooks) / sizeof(kLooks[0]); }
const Look* LookAt(size_t index) { return index < LookCount() ? &kLooks[index] : nullptr; }

float Animator::Random01() { return (random_() & 0xffffff) / float(0x1000000); }

void Animator::SetLook(const Look* look) {
    if (look == nullptr || look == look_) return;
    const bool first = look_ == nullptr;
    if (look->shape != shape_) {
        swapping_ = !first;
        if (first) shape_ = look->shape;
    } else {
        swapping_ = false;  // a pending swap back to the shape on screen
    }
    look_ = look;
    if ((look->motion & kSaccade) == 0) gaze_target_x_ = gaze_target_y_ = 0;
    if (first) {
        const EyeSpec* specs[2] = {&look->left, &look->right};
        for (int i = 0; i < 2; ++i) {
            const EyeSpec& s = *specs[i];
            eyes_[i] = {s.w, s.h, s.radius, s.lid_top, s.lid_slope, s.lid_bottom,
                        s.dx + look->gaze_x, s.dy + look->gaze_y};
        }
        top_ = FromHex(look->top);
        bottom_ = FromHex(look->bottom);
        for (int i = 0; i < kExtraCount; ++i) extras_[i] = (look->extras >> i) & 1 ? 1.0f : 0.0f;
        Step(0);
    }
}

void Animator::UpdateBlink(float dt) {
    const bool slow = (look_->motion & kSlowBlink) != 0;
    const bool can_blink = (look_->motion & (kBlink | kSlowBlink)) != 0 &&
                           shape_ != EyeShape::ArcUp && shape_ != EyeShape::ArcDown &&
                           shape_ != EyeShape::Cross;
    if (!blinking_) {
        blink_ = std::min(1.0f, blink_ + dt * 8);
        next_blink_ -= dt;
        if (can_blink && next_blink_ <= 0) {
            blinking_ = true;
            blink_clock_ = 0;
            blink_speed_ = slow ? 0.25f : 1.0f;
        }
        return;
    }
    blink_clock_ += dt * blink_speed_;
    constexpr float kClose = 0.07f, kHold = 0.04f, kOpen = 0.11f;
    const float t = blink_clock_;
    if (t < kClose) {
        blink_ = 1 - Smooth(t / kClose);
    } else if (t < kClose + kHold) {
        blink_ = 0;
    } else if (t < kClose + kHold + kOpen) {
        // A drowsy blink only half reopens before settling back.
        blink_ = Smooth((t - kClose - kHold) / kOpen);
    } else {
        blink_ = 1;
        blinking_ = false;
        if (double_blink_) {
            double_blink_ = false;
            next_blink_ = 0.12f;
        } else {
            next_blink_ = slow ? 3.0f + 3.0f * Random01() : 2.2f + 3.3f * Random01();
            double_blink_ = !slow && Random01() < 0.18f;
        }
    }
}

void Animator::UpdateGaze(float dt) {
    if ((look_->motion & kChase) != 0) {
        const float sx = kCentre + 90.0f * sinf(time_ * 1.15f);
        const float sy = 56.0f + 26.0f * sinf(time_ * 2.3f);
        gaze_target_x_ = (sx - kCentre) * 0.24f;
        gaze_target_y_ = (sy - kCentre) * 0.22f;
    } else if ((look_->motion & kSaccade) != 0) {
        next_saccade_ -= dt;
        if (next_saccade_ <= 0) {
            if (Random01() < 0.3f) {
                gaze_target_x_ = gaze_target_y_ = 0;
            } else {
                gaze_target_x_ = (Random01() * 2 - 1) * 16;
                gaze_target_y_ = (Random01() * 2 - 1) * 9;
            }
            next_saccade_ = 0.7f + 2.6f * Random01();
        }
    } else {
        gaze_target_x_ = gaze_target_y_ = 0;
    }
    const float k = 1 - expf(-dt / 0.05f);
    gaze_x_ = Approach(gaze_x_, gaze_target_x_, k);
    gaze_y_ = Approach(gaze_y_, gaze_target_y_, k);
}

void Animator::Step(float dt) {
    if (look_ == nullptr) return;
    time_ += dt;

    // Chase the look's geometry and colours.
    const float k = 1 - expf(-dt / 0.09f);
    const EyeSpec* specs[2] = {&look_->left, &look_->right};
    for (int i = 0; i < 2; ++i) {
        const EyeSpec& s = *specs[i];
        EyeState& e = eyes_[i];
        e.w = Approach(e.w, s.w, k);
        e.h = Approach(e.h, s.h, k);
        e.radius = Approach(e.radius, s.radius, k);
        e.lid_top = Approach(e.lid_top, s.lid_top, k);
        e.lid_slope = Approach(e.lid_slope, s.lid_slope, k);
        e.lid_bottom = Approach(e.lid_bottom, s.lid_bottom, k);
        e.dx = Approach(e.dx, s.dx + look_->gaze_x, k);
        e.dy = Approach(e.dy, s.dy + look_->gaze_y, k);
    }
    Rgb top = FromHex(look_->top), bottom = FromHex(look_->bottom);
    if ((look_->motion & kRainbow) != 0) {
        top = Hsv(time_ * 0.15f, 0.55f, 1.0f);
        bottom = Hsv(time_ * 0.15f + 0.12f, 0.85f, 1.0f);
    }
    const float kc = 1 - expf(-dt / 0.15f);
    top_ = Mix(top_, top, kc);
    bottom_ = Mix(bottom_, bottom, kc);
    const float ke = 1 - expf(-dt / 0.2f);
    for (int i = 0; i < kExtraCount; ++i) {
        extras_[i] = Approach(extras_[i], (look_->extras >> i) & 1 ? 1.0f : 0.0f, ke);
    }

    if (swapping_) {
        swap_ -= dt / 0.09f;
        if (swap_ <= 0) {
            swap_ = 0;
            shape_ = look_->shape;
            swapping_ = false;
        }
    } else {
        swap_ = std::min(1.0f, swap_ + dt / 0.13f);
    }

    UpdateBlink(dt);
    UpdateGaze(dt);

    if ((look_->extras & kMouth) != 0) {
        next_syllable_ -= dt;
        if (next_syllable_ <= 0) {
            mouth_target_ = Random01() < 0.2f ? 0 : 0.35f + 0.65f * Random01();
            next_syllable_ = 0.08f + 0.1f * Random01();
        }
    } else {
        mouth_target_ = 0;
    }
    mouth_ = Approach(mouth_, mouth_target_, 1 - expf(-dt / 0.035f));

    BuildEyes();
    BuildExtras();
}

void Animator::BuildEyes() {
    const uint16_t motion = look_->motion;
    const float t = time_ * look_->speed;
    float dx = 0, dy = 0, scale = 1, squash = 1;
    if (motion & kBreathe) scale *= 1 + 0.018f * sinf(kTau * t / 3.2f);
    if (motion & kBob) dy += 5 * sinf(kTau * 1.8f * t);
    if (motion & kBounce) dy += 5 - 12 * fabsf(sinf(kPi * 2.2f * t));
    if (motion & kShake) dx += 9 * sinf(kTau * 4.5f * t);
    if (motion & kJitter) {
        dx += 1.6f * sinf(kTau * 13 * t) + 0.8f * sinf(kTau * 29 * t);
        dy += 1.2f * sinf(kTau * 17 * t);
    }
    if (motion & kSway) dx += 14 * sinf(kTau * 0.7f * t);
    if (motion & kPulse) scale *= 1 + 0.12f * Heartbeat(t * 1.15f);
    if (motion & kSquash) {
        const float s = 0.5f + 0.5f * sinf(kTau * 0.9f * t);
        squash *= 1 - 0.25f * s;
        dy += 9 * s;
    }
    const float open = std::max(0.08f, blink_ * swap_);

    for (int i = 0; i < 2; ++i) {
        const EyeState& e = eyes_[i];
        SceneEye& out = scene_[i];
        out.side = i == 0 ? -1.0f : 1.0f;
        out.cx = kCentre + out.side * kEyeSpacing + e.dx + gaze_x_ + dx;
        out.cy = kCentre + e.dy + gaze_y_ + dy;
        out.w = e.w * scale;
        out.h = e.h * scale * squash;
        out.radius = e.radius;
        out.lid_top = e.lid_top;
        out.lid_slope = e.lid_slope;
        out.lid_bottom = e.lid_bottom;
        // Round eyes shut by losing height; other shapes are squeezed.
        out.sy = shape_ == EyeShape::Round ? 1.0f : open;
        if (shape_ == EyeShape::Round) out.h *= open;
        const float reach = std::max(out.w, out.h) * 0.62f + kMargin;
        out.box = BoxAround(out.cx, out.cy, reach, reach);
    }
    scene_top_ = top_;
    scene_bottom_ = bottom_;
    highlight_ = look_->highlight && shape_ == EyeShape::Round;
    bounds_ = Union(scene_[0].box, scene_[1].box);
}

void Animator::AddItem(Prim type, float a, float b, float c, float d, float e, Rgb color,
                       float alpha) {
    if (item_count_ >= kMaxItems || alpha < 0.01f) return;
    Item& item = items_[item_count_++];
    item = {type, a, b, c, d, e, color, std::min(alpha, 1.0f), {}};
    switch (type) {
        case Prim::Disc: item.box = BoxAround(a, b, c + 1, c + 1); break;
        case Prim::SoftEllipse: item.box = BoxAround(a, b, c, d); break;
        case Prim::Capsule:
            item.box = Union(BoxAround(a, b, e + 1, e + 1), BoxAround(c, d, e + 1, e + 1));
            break;
        case Prim::Drop:  // round end centred at (a, b), tip d above it
            item.box = {static_cast<int>(a - c) - 2, static_cast<int>(b - d) - 2,
                        static_cast<int>(a + c) + 2, static_cast<int>(b + c) + 2};
            break;
        case Prim::Ring: item.box = BoxAround(a, b, c + d + 1, c + d + 1); break;
        case Prim::Sparkle: item.box = BoxAround(a, b, c + 1, c + 1); break;
        case Prim::RoundBox: item.box = BoxAround(a, b, c + 1, d + 1); break;
    }
    bounds_ = Union(bounds_, item.box);
}

void Animator::BuildExtras() {
    item_count_ = 0;
    const float t = time_;
    const SceneEye& left = scene_[0];
    const SceneEye& right = scene_[1];
    const float half_h = std::max(eyes_[0].h, eyes_[1].h) / 2;
    const float eyes_y = (left.cy + right.cy) / 2;
    const Rgb white = {255, 255, 255};

    if (float a = extras_[0]; a > 0.01f) {  // blush
        for (const SceneEye* e : {&left, &right}) {
            AddItem(Prim::SoftEllipse, e->cx + e->side * 6, e->cy + half_h + 12, 20, 9, 0,
                    {255, 110, 165}, 0.78f * a);
        }
    }
    if (float a = extras_[1]; a > 0.01f) {  // tear, falling from the right eye
        const float p = fmodf(t * 0.55f, 1.0f);
        const float fade = p < 0.1f ? p / 0.1f : 1 - (p - 0.1f) / 0.9f;
        AddItem(Prim::Drop, right.cx + right.w * 0.36f, right.cy + half_h - 2 + 46 * p * p, 5.5f,
                11, 0, {120, 200, 255}, a * fade);
    }
    if (float a = extras_[2]; a > 0.01f) {  // Zzz drifting up and right
        for (int k = 0; k < 3; ++k) {
            const float p = fmodf(t * 0.33f + k / 3.0f, 1.0f);
            const float s = 6 + 8 * p;
            const float x = 176 + 34 * p, y = 80 - 58 * p;
            const float w = 1.6f + 0.8f * p;
            const float alpha = a * sinf(kPi * p);
            const Rgb c = {175, 188, 255};
            AddItem(Prim::Capsule, x - s, y - s, x + s, y - s, w, c, alpha);
            AddItem(Prim::Capsule, x + s, y - s, x - s, y + s, w, c, alpha);
            AddItem(Prim::Capsule, x - s, y + s, x + s, y + s, w, c, alpha);
        }
    }
    if (float a = extras_[3]; a > 0.01f) {  // sweat drop by the right eye
        AddItem(Prim::Drop, right.cx + right.w / 2 + 9,
                right.cy - half_h + 2 + 3 * sinf(kTau * 0.8f * t), 6, 12, 0, {150, 225, 255},
                0.9f * a);
    }
    if (float a = extras_[4]; a > 0.01f) {  // sparkles
        static constexpr float kSpots[3][2] = {{34, 60}, {208, 66}, {202, 188}};
        for (int k = 0; k < 3; ++k) {
            const float tw = 0.5f + 0.5f * sinf(kTau * (t * 0.9f + k * 0.37f));
            AddItem(Prim::Sparkle, kSpots[k][0], kSpots[k][1], 6 + 5 * tw, 0, 0,
                    Mix(white, scene_top_, 0.3f), a * (0.35f + 0.65f * tw));
        }
    }
    const float mouth_y = eyes_y + half_h + 22;
    if (float a = extras_[5]; a > 0.01f) {  // talking mouth
        const float hh = 2.5f + 8 * mouth_;
        AddItem(Prim::RoundBox, (left.cx + right.cx) / 2, mouth_y, 15, hh,
                std::min(15.0f, hh), Mix(scene_top_, scene_bottom_, 0.4f), a);
    }
    if (float a = extras_[6]; a > 0.01f) {  // surprised "o"
        AddItem(Prim::Ring, (left.cx + right.cx) / 2, mouth_y, 8, 2.6f, 0, scene_top_, a);
    }
    if (float a = extras_[7]; a > 0.01f) {  // thinking dots
        for (int k = 0; k < 3; ++k) {
            const float v = 0.5f + 0.5f * sinf(kTau * t - k * 1.2f);
            AddItem(Prim::Disc, 180 + 15 * k, 46, 4.5f, 0, 0, scene_top_, a * (0.3f + 0.7f * v));
        }
    }
    if (float a = extras_[8]; a > 0.01f) {  // brainstorm: dots orbiting the face
        for (int k = 0; k < 3; ++k) {
            const float angle = t * 2.2f + k * kTau / 3;
            const Rgb c = Hsv(k / 3.0f + t * 0.1f, 0.6f, 1.0f);
            AddItem(Prim::Disc, kCentre + 104 * cosf(angle), kCentre + 96 * sinf(angle), 5.5f, 0,
                    0, c, a);
            AddItem(Prim::Disc, kCentre + 104 * cosf(angle - 0.28f),
                    kCentre + 96 * sinf(angle - 0.28f), 3, 0, 0, c, 0.5f * a);
        }
    }
    if (float a = extras_[9]; a > 0.01f) {  // bubbles rising
        for (int k = 0; k < 3; ++k) {
            const float p = fmodf(t * 0.4f + k / 3.0f, 1.0f);
            AddItem(Prim::Ring, 36 + k * 84 + 8 * sinf(kTau * (p * 1.5f + k * 0.3f)), 228 - 150 * p,
                    4 + 4 * p, 1.4f, 0, {150, 235, 255}, a * 0.8f * sinf(kPi * p));
        }
    }
    if (float a = extras_[10]; a > 0.01f) {  // glowing star tracked by the eyes
        const float sx = kCentre + 90.0f * sinf(t * 1.15f);
        const float sy = 56.0f + 26.0f * sinf(t * 2.3f);
        const float tw = 0.7f + 0.3f * sinf(kTau * t * 2.2f);
        const Rgb gold = {255, 230, 110};
        AddItem(Prim::Sparkle, sx, sy, 10.0f + 3.0f * tw, 0, 0, gold, a);
        AddItem(Prim::Disc, sx, sy, 4.5f, 0, 0, white, 0.9f * a);
        for (int k = 1; k <= 2; ++k) {
            const float dt_trail = k * 0.14f;
            const float tx = kCentre + 90.0f * sinf((t - dt_trail) * 1.15f);
            const float ty = 56.0f + 26.0f * sinf((t - dt_trail) * 2.3f);
            AddItem(Prim::Disc, tx, ty, 3.6f - k * 0.9f, 0, 0, gold, a * (0.55f - k * 0.18f));
        }
    }

    // Keep the bounds on screen.
    bounds_.x0 = std::max(bounds_.x0, 0);
    bounds_.y0 = std::max(bounds_.y0, 0);
    bounds_.x1 = std::min(bounds_.x1, kScreen - 1);
    bounds_.y1 = std::min(bounds_.y1, kScreen - 1);
}

float Animator::EyeDistance(const SceneEye& e, float x, float y) const {
    const float px = x - e.cx;
    float py = y - e.cy;
    switch (shape_) {
        case EyeShape::Round: {
            const float hw = e.w / 2, hh = e.h / 2;
            const float r = std::min(e.radius * std::min(e.w, e.h), std::min(hw, hh));
            float d = SdRoundBox(px, py, hw, hh, r);
            // Upper lid: a sloped line; the inner corner is towards the centre.
            const float lid_y = -hh + e.lid_top * e.h + e.lid_slope * px * -e.side;
            d = std::max(d, (lid_y - py) / sqrtf(1 + e.lid_slope * e.lid_slope));
            if (e.lid_bottom > 0.001f) {
                // Happy crescent: a large circle bites the bottom off.
                const float rc = e.w * 0.85f;
                const float ccy = hh - e.lid_bottom * e.h + rc;
                d = std::max(d, rc - Length(px, py - ccy));
                // Nothing is left below the crescent's tips; without this the
                // glow would outline the bitten-off part.
                const float tip_y = ccy - sqrtf(std::max(rc * rc - hw * hw, 0.0f));
                d = std::max(d, py - tip_y);
            }
            return d;
        }
        default: break;
    }
    // Other shapes are squeezed vertically to blink or swap.
    py /= e.sy;
    float d;
    switch (shape_) {
        case EyeShape::Heart: {
            const float s = e.h / 1.104f;
            d = SdHeart(px / s, (e.h / 2 - py) / s) * s;
            break;
        }
        case EyeShape::Cross: {
            const float l = std::min(e.w, e.h) * 0.36f;
            const float t = std::min(e.w, e.h) * 0.1f;
            d = std::min(SdSegment(px, py, -l, -l, l, l), SdSegment(px, py, -l, l, l, -l)) - t;
            break;
        }
        case EyeShape::ArcUp:
        case EyeShape::ArcDown: {
            const float r = e.w * 0.42f;
            const float t = std::max(4.0f, e.w * 0.075f);
            const float dir = shape_ == EyeShape::ArcUp ? 1.0f : -1.0f;
            const float cy = dir * r * 0.35f;
            if ((py - cy) * dir <= 0) {
                d = fabsf(Length(px, py - cy) - r) - t;
            } else {
                d = std::min(Length(px - r, py - cy), Length(px + r, py - cy)) - t;
            }
            break;
        }
        case EyeShape::Star: {
            const float s = std::min(e.w, e.h) * 0.5f;
            d = SdStar5(px, -py + s * 0.08f, s * 0.92f, 0.48f) - s * 0.08f;
            break;
        }
        default: d = 1e6f; break;
    }
    return d * std::min(1.0f, e.sy);
}

Rgb Animator::Shade(int x, int y) const {
    Rgb c = Background(y);
    const float fx = x + 0.5f, fy = y + 0.5f;
    const SceneEye& e = fx < (scene_[0].cx + scene_[1].cx) / 2 ? scene_[0] : scene_[1];
    if (Contains(e.box, x, y)) {
        const float d = EyeDistance(e, fx, fy);
        if (d < kGlow) {
            float g = 1 - std::max(d, 0.0f) / kGlow;
            g = g * g * glow_ * 0.55f;
            const Rgb mid = Mix(scene_top_, scene_bottom_, 0.5f);
            c = {c.r + mid.r * g, c.g + mid.g * g, c.b + mid.b * g};
        }
        if (d < 0.5f) {
            const float top = e.cy - e.h * e.sy / 2;
            Rgb fill = Mix(scene_top_, scene_bottom_, Clamp01((fy - top) / std::max(1.0f, e.h)));
            if (highlight_) {
                const float m = std::min(e.w, e.h);
                const float h1 =
                    Length(fx - (e.cx - e.w * 0.2f), fy - (e.cy - e.h * 0.22f)) - m * 0.14f;
                const float h2 =
                    Length(fx - (e.cx + e.w * 0.14f), fy - (e.cy + e.h * 0.2f)) - m * 0.06f;
                fill = Mix(fill, {255, 255, 255}, Clamp01(0.5f - h1) * 0.9f);
                fill = Mix(fill, {255, 255, 255}, Clamp01(0.5f - h2) * 0.6f);
            }
            c = Mix(c, fill, Clamp01(0.5f - d));
        }
    }

    for (int i = 0; i < item_count_; ++i) {
        const Item& item = items_[i];
        if (!Contains(item.box, x, y)) continue;
        float coverage;
        switch (item.type) {
            case Prim::Disc: coverage = Clamp01(0.5f - (Length(fx - item.a, fy - item.b) - item.c)); break;
            case Prim::SoftEllipse: {
                const float qx = (fx - item.a) / item.c, qy = (fy - item.b) / item.d;
                coverage = Clamp01((1 - (qx * qx + qy * qy)) * 1.6f);
                break;
            }
            case Prim::Capsule:
                coverage = Clamp01(
                    0.5f - (SdSegment(fx, fy, item.a, item.b, item.c, item.d) - item.e));
                break;
            case Prim::Drop:
                coverage =
                    Clamp01(0.5f - SdDrop(fx - item.a, item.b - fy, item.c, 0.5f, item.d));
                break;
            case Prim::Ring:
                coverage = Clamp01(
                    0.5f - (fabsf(Length(fx - item.a, fy - item.b) - item.c) - item.d));
                break;
            case Prim::Sparkle: {
                const float s = item.c;
                const float d = std::min(SdRhombus(fx - item.a, fy - item.b, s, s * 0.22f),
                                         SdRhombus(fx - item.a, fy - item.b, s * 0.22f, s));
                coverage = Clamp01(0.5f - d);
                break;
            }
            case Prim::RoundBox:
                coverage = Clamp01(
                    0.5f - SdRoundBox(fx - item.a, fy - item.b, item.c, item.d, item.e));
                break;
            default: coverage = 0; break;
        }
        if (coverage > 0) c = Mix(c, item.color, coverage * item.alpha);
    }
    return c;
}

void Animator::Render(int x0, int y0, int x1, int y1, uint16_t* out) const {
    for (int y = y0; y <= y1; ++y) {
        const bool row_busy = y >= bounds_.y0 && y <= bounds_.y1;
        const Rgb background = Background(y);
        for (int x = x0; x <= x1; ++x) {
            const bool busy = row_busy && x >= bounds_.x0 && x <= bounds_.x1;
            *out++ = Pack(busy ? Shade(x, y) : background, x, y);
        }
    }
}

}  // namespace sesame::colorface
