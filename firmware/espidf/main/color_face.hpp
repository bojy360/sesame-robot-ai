#pragma once

#include <cstddef>
#include <cstdint>

// Procedural colour faces for the 240x240 TFT: two glowing eyes described by
// a few numbers (size, lids, colour) plus small decorations (blush, tears,
// Zzz, sparkles, a talking mouth). Expressions blend into each other, blink
// and look around on their own. Plain C++ with no ESP-IDF dependency, so the
// renderer can also run on a desktop to preview the faces.

namespace sesame::colorface {

constexpr int kScreen = 240;

struct Rect {
    int x0 = 0, y0 = 0, x1 = -1, y1 = -1;  // inclusive
    bool empty() const { return x1 < x0 || y1 < y0; }
};

Rect Union(const Rect& a, const Rect& b);

struct Rgb {
    float r = 0, g = 0, b = 0;  // 0-255
};

enum class EyeShape : uint8_t { Round, Heart, Cross, ArcUp, ArcDown, Star };

// Eye geometry in panel pixels, relative to the default eye centre.
struct EyeSpec {
    float w, h;         // size
    float radius;       // corner radius, fraction of min(w, h)
    float lid_top;      // fraction of the height hidden by the upper lid
    float lid_slope;    // upper lid slope; > 0 lowers the inner corner (angry)
    float lid_bottom;   // curved lower cut, 0-1 (happy crescent)
    float dx, dy;       // offset of this eye
};

struct Look;

// Colour expression for a firmware face name (after FindFace() aliasing);
// nullptr when the face has no colour version (e.g. rock-paper-scissors).
const Look* FindLook(const char* name);
const char* LookName(const Look* look);
size_t LookCount();
const Look* LookAt(size_t index);

class Animator {
public:
    using RandomFn = uint32_t (*)();
    explicit Animator(RandomFn random) : random_(random) {}

    // Blends to `look` (nullptr is ignored). The first look is shown at once.
    void SetLook(const Look* look);
    // Advances the animation by `dt` seconds and builds the frame.
    void Step(float dt);
    // Pixels the current frame draws on top of the background.
    Rect Bounds() const { return bounds_; }
    // Fills rows y0..y1, columns x0..x1 (inclusive) of the current frame as
    // big-endian RGB565, row-major with a stride of x1 - x0 + 1.
    void Render(int x0, int y0, int x1, int y1, uint16_t* out) const;

private:
    enum class Prim : uint8_t { Disc, SoftEllipse, Capsule, Drop, Ring, Sparkle, RoundBox };
    struct Item {
        Prim type;
        float a, b, c, d, e;  // shape parameters, see AddItem callers
        Rgb color;
        float alpha;
        Rect box;
    };
    struct EyeState {
        float w, h, radius, lid_top, lid_slope, lid_bottom, dx, dy;
    };
    struct SceneEye {
        float cx, cy, w, h, radius, lid_top, lid_slope, lid_bottom, side;
        float sy;  // vertical squeeze of non-round shapes (blink, shape swap)
        Rect box;
    };

    static constexpr int kMaxItems = 24;
    static constexpr int kExtraCount = 11;

    float Random01();
    void UpdateBlink(float dt);
    void UpdateGaze(float dt);
    void BuildEyes();
    void BuildExtras();
    void AddItem(Prim type, float a, float b, float c, float d, float e, Rgb color, float alpha);
    float EyeDistance(const SceneEye& eye, float x, float y) const;
    Rgb Shade(int x, int y) const;

    RandomFn random_;
    const Look* look_ = nullptr;
    float time_ = 0;

    // Smoothed state, chasing look_.
    EyeState eyes_[2] = {};
    Rgb top_, bottom_;
    float extras_[kExtraCount] = {};
    EyeShape shape_ = EyeShape::Round;
    // Shape change: eyes squeeze shut, swap shape, reopen. 1 = open.
    float swap_ = 1;
    bool swapping_ = false;

    // Blink: 1 = open.
    float blink_ = 1;
    float blink_clock_ = 0;
    float next_blink_ = 2;
    bool blinking_ = false;
    bool double_blink_ = false;
    float blink_speed_ = 1;

    float gaze_x_ = 0, gaze_y_ = 0;
    float gaze_target_x_ = 0, gaze_target_y_ = 0;
    float next_saccade_ = 1;

    float mouth_ = 0, mouth_target_ = 0;
    float next_syllable_ = 0;

    SceneEye scene_[2] = {};
    Rgb scene_top_, scene_bottom_;
    float glow_ = 0.5f;
    bool highlight_ = false;
    Item items_[kMaxItems] = {};
    int item_count_ = 0;
    Rect bounds_;
};

}  // namespace sesame::colorface
