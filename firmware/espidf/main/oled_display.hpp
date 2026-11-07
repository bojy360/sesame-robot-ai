#pragma once

#include <array>
#include <cstdint>

extern "C" {
#include "driver/spi_master.h"
#include "esp_err.h"
}

namespace sesame {

// Seven-pin SPI face display, selected with SESAME_DISPLAY in the project
// CMakeLists.txt:
//   SESAME_DISPLAY_SSD1306  0.96-inch 128x64 SSD1306 OLED (4SPI)
//   SESAME_DISPLAY_ST7789   1.3-inch 240x240 ST7789 IPS TFT
// Both modules order their pins GND VCC CLK DATA RES DC CS/BLK: the OLED's CS
// and the TFT's BLK (backlight) sit in the same place and share one GPIO, so
// either module plugs into the same wiring. The PCA9685 stays on the separate
// I2C bus at GPIO 8/9 on both boards.
#if defined(SESAME_DISPLAY_ST7789) && defined(SESAME_DISPLAY_SSD1306)
#error "Select exactly one SESAME_DISPLAY"
#endif

struct OledPins {
#if defined(SESAME_BOARD_SUPERMINI)
    // SuperMini: edge pins only (GPIO 14-18 and 21 are back-side pads).
    int sclk = 11;      // OLED D0 / TFT SCL
    int mosi = 12;      // OLED D1 / TFT SDA
    int reset = 10;     // RES
    int dc = 13;        // DC
    int cs_or_bl = 7;   // OLED CS / TFT BLK
#else
    // ESP32-S3 N16R8 carrier.
    int sclk = 11;      // OLED D0 / TFT SCL
    int mosi = 12;      // OLED D1 / TFT SDA
    int reset = 15;     // RES
    int dc = 14;        // DC
    int cs_or_bl = 13;  // OLED CS / TFT BLK
#endif
};

// Faces are 128x64 monochrome image2cpp bitmaps on every display. The ST7789
// path scales them to 240x120 with 2x2 supersampling, centred on the panel.
class OledDisplay {
public:
    static constexpr int kWidth = 128;
    static constexpr int kHeight = 64;
    static constexpr size_t kBufferSize = kWidth * kHeight / 8;
    // The App's 16x16 pixel drawings (DoodleArtist).
    static constexpr int kCanvasSize = 16;
    static constexpr int kCanvasCells = kCanvasSize * kCanvasSize;

    explicit OledDisplay(OledPins pins = {}) : pins_(pins) {}

    esp_err_t Initialize();
    esp_err_t DrawImage2CppBitmap(const uint8_t* bitmap);
    esp_err_t Clear();
    // Draws a row of large digits (0-9 only) centred on the screen, e.g. a
    // BLE pairing passkey.
    esp_err_t DrawDigits(const char* digits);
    // Draws a kCanvasSize x kCanvasSize picture, one RGB888 colour per cell
    // in row-major order. The TFT fills the screen with 15x15-pixel cells;
    // the OLED shows a centred 64x64 image with cells unlike `background` lit.
    esp_err_t DrawCanvas(const uint32_t* cells, uint32_t background);

    // Full-colour drawing for the procedural faces (ST7789 only).
#if defined(SESAME_DISPLAY_ST7789)
    static constexpr bool kSupportsColor = true;
#else
    static constexpr bool kSupportsColor = false;
#endif
    static constexpr int kPanelPixels = 240;
    // Fills rows y0..y1, columns x0..x1 (inclusive) with big-endian RGB565
    // pixels, row-major with a stride of x1 - x0 + 1.
    using RegionFiller = void (*)(void* context, int x0, int y0, int x1, int y1,
                                  uint16_t* pixels);
    // Redraws the panel rectangle x0..x1, y0..y1 (inclusive, 0-239) band by
    // band; `fill` renders the next band while the previous one is sent.
    esp_err_t DrawRegion(int x0, int y0, int x1, int y1, RegionFiller fill, void* context);
    bool ready() const { return ready_; }
    const OledPins& pins() const { return pins_; }

private:
    esp_err_t InitializePanel();
    // ST7789 only: opens a write window over visible columns x0..x1 and rows
    // y0..y1, and blanks the whole panel.
    esp_err_t SetWindow(int x0, int x1, int y0, int y1);
    esp_err_t BlankPanel();
    esp_err_t SendCommand(uint8_t command);
    esp_err_t SendCommands(const uint8_t* commands, size_t length);
    esp_err_t SendData(const uint8_t* data, size_t length);
    esp_err_t Flush();

    OledPins pins_;
    spi_device_handle_t device_ = nullptr;
    // Page-major SSD1306 layout: eight vertical pixels per byte.
    std::array<uint8_t, kBufferSize> framebuffer_{};
    // ST7789 only: DMA-capable RGB565 buffer for a band of panel rows.
    uint8_t* line_buffer_ = nullptr;
    // ST7789 only: second band buffer so DrawRegion renders while it sends.
    uint8_t* band_buffer_ = nullptr;
    // ST7789 only: a canvas or colour face covered the rows outside the
    // face band.
    bool panel_dirty_ = false;
    bool ready_ = false;
};

}  // namespace sesame
