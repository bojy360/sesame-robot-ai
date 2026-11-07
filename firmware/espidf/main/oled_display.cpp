#include "oled_display.hpp"

#include <algorithm>
#include <cstring>

#include "sdkconfig.h"

extern "C" {
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_oled";
constexpr spi_host_device_t kSpiHost = SPI2_HOST;

#if defined(SESAME_DISPLAY_ST7789)
constexpr char kPanelName[] = "ST7789";
constexpr int kPanelSize = 240;
// The 128x64 faces scale by 1.875 to 240x120, centred vertically.
constexpr int kFaceHeight = OledDisplay::kHeight * kPanelSize / OledDisplay::kWidth;
constexpr int kFaceTop = (kPanelSize - kFaceHeight) / 2;
constexpr int kBandRows = 20;
constexpr size_t kBandBytes = kPanelSize * kBandRows * 2;
// The ST7789 has 240x320 RAM; turned by 180 degrees the visible rows start at 80.
#if CONFIG_SESAME_TFT_ROTATE_180
constexpr uint8_t kMadctl = 0xC0;  // MY | MX
constexpr int kRowOffset = 80;
#else
constexpr uint8_t kMadctl = 0x00;
constexpr int kRowOffset = 0;
#endif
constexpr size_t kMaxTransfer = kBandBytes;
constexpr int kSpiMode = 3;  // Modules without CS only latch data in mode 3.
constexpr int kSpiClockHz = CONFIG_SESAME_TFT_SPI_MHZ * 1000 * 1000;
#else
constexpr char kPanelName[] = "SSD1306";
constexpr size_t kMaxTransfer = OledDisplay::kBufferSize;
constexpr int kSpiMode = 0;
constexpr int kSpiClockHz = 8 * 1000 * 1000;
#endif

}  // namespace

esp_err_t OledDisplay::Initialize() {
    const spi_bus_config_t bus_config = {
        .mosi_io_num = pins_.mosi,
        .miso_io_num = -1,
        .sclk_io_num = pins_.sclk,
        .quadwp_io_num = -1,
        .quadhd_io_num = -1,
        .data4_io_num = -1,
        .data5_io_num = -1,
        .data6_io_num = -1,
        .data7_io_num = -1,
        .data_io_default_level = false,
        .max_transfer_sz = static_cast<int>(kMaxTransfer),
        .dma_burst_size = 0,
        .flags = SPICOMMON_BUSFLAG_MASTER,
        .isr_cpu_id = ESP_INTR_CPU_AFFINITY_AUTO,
        .intr_flags = 0,
    };
    ESP_RETURN_ON_ERROR(spi_bus_initialize(kSpiHost, &bus_config, SPI_DMA_CH_AUTO),
                        kLogTag, "initialize SPI bus");

    const spi_device_interface_config_t device_config = {
        .command_bits = 0,
        .address_bits = 0,
        .dummy_bits = 0,
        .mode = kSpiMode,
        .clock_source = SPI_CLK_SRC_DEFAULT,
        .duty_cycle_pos = 128,
        .cs_ena_pretrans = 0,
        .cs_ena_posttrans = 0,
        .clock_speed_hz = kSpiClockHz,
        .input_delay_ns = 0,
        .sample_point = SPI_SAMPLING_POINT_PHASE_0,
#if defined(SESAME_DISPLAY_ST7789)
        .spics_io_num = -1,  // The TFT has no CS pin; cs_or_bl drives its backlight.
#else
        .spics_io_num = pins_.cs_or_bl,
#endif
        .flags = 0,
        .queue_size = 1,
        .pre_cb = nullptr,
        .post_cb = nullptr,
    };
    esp_err_t error = spi_bus_add_device(kSpiHost, &device_config, &device_);
    if (error != ESP_OK) {
        spi_bus_free(kSpiHost);
        return error;
    }

    uint64_t output_mask = (1ULL << pins_.dc) | (1ULL << pins_.reset);
#if defined(SESAME_DISPLAY_ST7789)
    if (pins_.cs_or_bl >= 0) output_mask |= 1ULL << pins_.cs_or_bl;
#endif
    const gpio_config_t output_config = {
        .pin_bit_mask = output_mask,
        .mode = GPIO_MODE_OUTPUT,
        .pull_up_en = GPIO_PULLUP_DISABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_DISABLE,
    };
    error = gpio_config(&output_config);
    if (error != ESP_OK) return error;
#if defined(SESAME_DISPLAY_ST7789)
    // Keep the backlight off until the panel RAM is cleared.
    if (pins_.cs_or_bl >= 0) gpio_set_level(static_cast<gpio_num_t>(pins_.cs_or_bl), 0);
#endif

    gpio_set_level(static_cast<gpio_num_t>(pins_.reset), 0);
    vTaskDelay(pdMS_TO_TICKS(20));
    gpio_set_level(static_cast<gpio_num_t>(pins_.reset), 1);
    vTaskDelay(pdMS_TO_TICKS(120));

    ESP_RETURN_ON_ERROR(InitializePanel(), kLogTag, "initialize %s", kPanelName);
    ready_ = true;
    ESP_RETURN_ON_ERROR(Clear(), kLogTag, "clear %s", kPanelName);
#if defined(SESAME_DISPLAY_ST7789)
    if (pins_.cs_or_bl >= 0) gpio_set_level(static_cast<gpio_num_t>(pins_.cs_or_bl), 1);
#endif
    ESP_LOGI(kLogTag, "%s SPI ready: CLK=%d DATA=%d RES=%d DC=%d CS/BLK=%d", kPanelName,
             pins_.sclk, pins_.mosi, pins_.reset, pins_.dc, pins_.cs_or_bl);
    return ESP_OK;
}

esp_err_t OledDisplay::SendCommand(uint8_t command) {
    return SendCommands(&command, 1);
}

esp_err_t OledDisplay::SendCommands(const uint8_t* commands, size_t length) {
    if (device_ == nullptr || commands == nullptr || length == 0) return ESP_ERR_INVALID_ARG;
    gpio_set_level(static_cast<gpio_num_t>(pins_.dc), 0);
    spi_transaction_t transaction = {};
    transaction.length = length * 8;
    transaction.tx_buffer = commands;
    return spi_device_transmit(device_, &transaction);
}

esp_err_t OledDisplay::SendData(const uint8_t* data, size_t length) {
    if (device_ == nullptr || data == nullptr || length == 0) return ESP_ERR_INVALID_ARG;
    gpio_set_level(static_cast<gpio_num_t>(pins_.dc), 1);
    spi_transaction_t transaction = {};
    transaction.length = length * 8;
    transaction.tx_buffer = data;
    return spi_device_transmit(device_, &transaction);
}

#if defined(SESAME_DISPLAY_ST7789)

namespace {

// RGB888 to the panel's big-endian RGB565.
uint16_t Rgb565(uint32_t rgb) {
    const uint32_t r = (rgb >> 16) & 0xff;
    const uint32_t g = (rgb >> 8) & 0xff;
    const uint32_t b = rgb & 0xff;
    const uint16_t rgb565 = static_cast<uint16_t>(((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3));
    return static_cast<uint16_t>((rgb565 >> 8) | (rgb565 << 8));
}

// The menuconfig face colour at `level`/4 brightness over black.
uint16_t FaceColor(int level) {
    constexpr uint32_t kRgb = CONFIG_SESAME_TFT_FACE_COLOR;
    return Rgb565(((((kRgb >> 16) & 0xff) * level / 4) << 16) |
                  ((((kRgb >> 8) & 0xff) * level / 4) << 8) | ((kRgb & 0xff) * level / 4));
}

}  // namespace

esp_err_t OledDisplay::InitializePanel() {
    line_buffer_ = static_cast<uint8_t*>(heap_caps_malloc(kBandBytes, MALLOC_CAP_DMA));
    ESP_RETURN_ON_FALSE(line_buffer_ != nullptr, ESP_ERR_NO_MEM, kLogTag, "line buffer");
    // Optional: without it DrawRegion renders and sends one band at a time.
    band_buffer_ = static_cast<uint8_t*>(heap_caps_malloc(kBandBytes, MALLOC_CAP_DMA));

    ESP_RETURN_ON_ERROR(SendCommand(0x01), kLogTag, "software reset");
    vTaskDelay(pdMS_TO_TICKS(150));
    ESP_RETURN_ON_ERROR(SendCommand(0x11), kLogTag, "sleep out");
    vTaskDelay(pdMS_TO_TICKS(120));
    static constexpr uint8_t kColorMode = 0x55;  // 16-bit RGB565
    ESP_RETURN_ON_ERROR(SendCommand(0x3A), kLogTag, "COLMOD");
    ESP_RETURN_ON_ERROR(SendData(&kColorMode, 1), kLogTag, "COLMOD");
    ESP_RETURN_ON_ERROR(SendCommand(0x36), kLogTag, "MADCTL");
    ESP_RETURN_ON_ERROR(SendData(&kMadctl, 1), kLogTag, "MADCTL");
    // IPS panels show inverted colours unless inversion is on.
    ESP_RETURN_ON_ERROR(SendCommand(CONFIG_SESAME_TFT_INVERT ? 0x21 : 0x20), kLogTag,
                        "inversion");
    ESP_RETURN_ON_ERROR(SendCommand(0x13), kLogTag, "normal mode");
    ESP_RETURN_ON_ERROR(SendCommand(0x29), kLogTag, "display on");
    vTaskDelay(pdMS_TO_TICKS(20));

    // Blank the whole panel once; Flush only redraws the face band.
    return BlankPanel();
}

esp_err_t OledDisplay::SetWindow(int x0, int x1, int y0, int y1) {
    y0 += kRowOffset;
    y1 += kRowOffset;
    const uint8_t columns[] = {0, static_cast<uint8_t>(x0), 0, static_cast<uint8_t>(x1)};
    const uint8_t rows[] = {static_cast<uint8_t>(y0 >> 8), static_cast<uint8_t>(y0),
                            static_cast<uint8_t>(y1 >> 8), static_cast<uint8_t>(y1)};
    ESP_RETURN_ON_ERROR(SendCommand(0x2A), kLogTag, "CASET");
    ESP_RETURN_ON_ERROR(SendData(columns, sizeof(columns)), kLogTag, "CASET");
    ESP_RETURN_ON_ERROR(SendCommand(0x2B), kLogTag, "RASET");
    ESP_RETURN_ON_ERROR(SendData(rows, sizeof(rows)), kLogTag, "RASET");
    return SendCommand(0x2C);  // RAMWR
}

esp_err_t OledDisplay::BlankPanel() {
    ESP_RETURN_ON_ERROR(SetWindow(0, kPanelSize - 1, 0, kPanelSize - 1), kLogTag, "blank window");
    memset(line_buffer_, 0, kBandBytes);
    for (int row = 0; row < kPanelSize; row += kBandRows) {
        ESP_RETURN_ON_ERROR(SendData(line_buffer_, kBandBytes), kLogTag, "blank");
    }
    panel_dirty_ = false;
    return ESP_OK;
}

esp_err_t OledDisplay::DrawCanvas(const uint32_t* cells, uint32_t background) {
    (void)background;  // Every cell carries its own colour on the TFT.
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (cells == nullptr) return ESP_ERR_INVALID_ARG;
    constexpr int kCell = kPanelSize / kCanvasSize;
    ESP_RETURN_ON_ERROR(SetWindow(0, kPanelSize - 1, 0, kPanelSize - 1), kLogTag, "canvas window");
    panel_dirty_ = true;
    auto* pixels = reinterpret_cast<uint16_t*>(line_buffer_);
    for (int band = 0; band < kPanelSize; band += kBandRows) {
        for (int dy = 0; dy < kBandRows; ++dy) {
            const uint32_t* row = cells + ((band + dy) / kCell) * kCanvasSize;
            uint16_t* out = pixels + dy * kPanelSize;
            for (int x = 0; x < kCanvasSize; ++x) {
                std::fill_n(out + x * kCell, kCell, Rgb565(row[x]));
            }
        }
        ESP_RETURN_ON_ERROR(SendData(line_buffer_, kBandBytes), kLogTag, "canvas band");
    }
    return ESP_OK;
}

esp_err_t OledDisplay::DrawRegion(int x0, int y0, int x1, int y1, RegionFiller fill,
                                  void* context) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (fill == nullptr) return ESP_ERR_INVALID_ARG;
    x0 = std::max(x0, 0);
    y0 = std::max(y0, 0);
    x1 = std::min(x1, kPanelSize - 1);
    y1 = std::min(y1, kPanelSize - 1);
    if (x1 < x0 || y1 < y0) return ESP_OK;
    const int width = x1 - x0 + 1;
    const int band_rows = std::max<int>(1, kBandBytes / (width * 2));
    ESP_RETURN_ON_ERROR(SetWindow(x0, x1, y0, y1), kLogTag, "region window");
    panel_dirty_ = true;
    gpio_set_level(static_cast<gpio_num_t>(pins_.dc), 1);

    // Ping-pong: band n + 1 is rendered while DMA sends band n.
    uint8_t* buffers[2] = {line_buffer_, band_buffer_ != nullptr ? band_buffer_ : line_buffer_};
    spi_transaction_t transactions[2] = {};
    bool pending = false;
    esp_err_t error = ESP_OK;
    auto wait = [&]() {
        if (!pending) return;
        spi_transaction_t* done = nullptr;
        const esp_err_t result = spi_device_get_trans_result(device_, &done, portMAX_DELAY);
        if (error == ESP_OK) error = result;
        pending = false;
    };
    int which = 0;
    for (int y = y0; y <= y1 && error == ESP_OK; y += band_rows) {
        const int rows = std::min(band_rows, y1 - y + 1);
        // A single buffer must finish sending before it is rendered again.
        if (band_buffer_ == nullptr) wait();
        fill(context, x0, y, x1, y + rows - 1, reinterpret_cast<uint16_t*>(buffers[which]));
        wait();
        spi_transaction_t& transaction = transactions[which];
        transaction = {};
        transaction.length = static_cast<size_t>(rows) * width * 16;
        transaction.tx_buffer = buffers[which];
        error = spi_device_queue_trans(device_, &transaction, portMAX_DELAY);
        pending = error == ESP_OK;
        which ^= 1;
    }
    wait();
    return error;
}

esp_err_t OledDisplay::Flush() {
    // Two sample positions per panel pixel along each axis (2x2 supersampling)
    // so the 1.875x scale gives even strokes instead of 1/2-pixel jitter.
    static uint8_t sample_x[kPanelSize][2];
    static uint8_t sample_y[kFaceHeight][2];
    static uint16_t palette[5];
    static bool tables_ready = false;
    if (!tables_ready) {
        for (int x = 0; x < kPanelSize; ++x) {
            sample_x[x][0] = static_cast<uint8_t>((x * 4 + 1) * kWidth / (kPanelSize * 4));
            sample_x[x][1] = static_cast<uint8_t>((x * 4 + 3) * kWidth / (kPanelSize * 4));
        }
        for (int y = 0; y < kFaceHeight; ++y) {
            sample_y[y][0] = static_cast<uint8_t>((y * 4 + 1) * kHeight / (kFaceHeight * 4));
            sample_y[y][1] = static_cast<uint8_t>((y * 4 + 3) * kHeight / (kFaceHeight * 4));
        }
        for (int level = 0; level <= 4; ++level) palette[level] = FaceColor(level);
        tables_ready = true;
    }
    auto lit = [this](int x, int y) {
        return (framebuffer_[(y / 8) * kWidth + x] >> (y & 7)) & 1;
    };

    // A canvas left pixels above and below the face band.
    if (panel_dirty_) ESP_RETURN_ON_ERROR(BlankPanel(), kLogTag, "blank after canvas");
    ESP_RETURN_ON_ERROR(SetWindow(0, kPanelSize - 1, kFaceTop, kFaceTop + kFaceHeight - 1), kLogTag,
                        "face window");

    auto* pixels = reinterpret_cast<uint16_t*>(line_buffer_);
    for (int band = 0; band < kFaceHeight; band += kBandRows) {
        const int band_rows = std::min(kBandRows, kFaceHeight - band);
        for (int dy = 0; dy < band_rows; ++dy) {
            const uint8_t* sy = sample_y[band + dy];
            uint16_t* out = pixels + dy * kPanelSize;
            for (int x = 0; x < kPanelSize; ++x) {
                const uint8_t* sx = sample_x[x];
                out[x] = palette[lit(sx[0], sy[0]) + lit(sx[1], sy[0]) + lit(sx[0], sy[1]) +
                                 lit(sx[1], sy[1])];
            }
        }
        ESP_RETURN_ON_ERROR(SendData(line_buffer_, band_rows * kPanelSize * 2), kLogTag,
                            "face band");
    }
    return ESP_OK;
}

#else  // SSD1306

esp_err_t OledDisplay::InitializePanel() {
    // SSD1306, 128x64, internal charge pump, horizontal addressing.
    static constexpr uint8_t kInitCommands[] = {
        0xAE,       // display off
        0xD5, 0x80,
        0xA8, 0x3F,
        0xD3, 0x00,
        0x40,
        0x8D, 0x14,
        0x20, 0x00,
        0xA1,
        0xC8,
        0xDA, 0x12,
        0x81, 0xCF,
        0xD9, 0xF1,
        0xDB, 0x40,
        0xA4,
        0xA6,
        0x2E,
        0xAF,
    };
    return SendCommands(kInitCommands, sizeof(kInitCommands));
}

esp_err_t OledDisplay::DrawCanvas(const uint32_t* cells, uint32_t background) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (cells == nullptr) return ESP_ERR_INVALID_ARG;
    constexpr int kCell = kHeight / kCanvasSize;
    constexpr int kLeft = (kWidth - kHeight) / 2;
    framebuffer_.fill(0);
    for (int i = 0; i < kCanvasCells; ++i) {
        if (cells[i] == background) continue;
        for (int dy = 0; dy < kCell; ++dy) {
            const int y = (i / kCanvasSize) * kCell + dy;
            for (int dx = 0; dx < kCell; ++dx) {
                const int x = kLeft + (i % kCanvasSize) * kCell + dx;
                framebuffer_[(y / 8) * kWidth + x] |= static_cast<uint8_t>(1U << (y & 7));
            }
        }
    }
    return Flush();
}

esp_err_t OledDisplay::DrawRegion(int, int, int, int, RegionFiller, void*) {
    return ESP_ERR_NOT_SUPPORTED;
}

esp_err_t OledDisplay::Flush() {
    static constexpr uint8_t kWindow[] = {0x21, 0, 127, 0x22, 0, 7};
    ESP_RETURN_ON_ERROR(SendCommands(kWindow, sizeof(kWindow)), kLogTag,
                        "set SSD1306 window");
    return SendData(framebuffer_.data(), framebuffer_.size());
}

#endif

esp_err_t OledDisplay::Clear() {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    framebuffer_.fill(0);
    return Flush();
}

esp_err_t OledDisplay::DrawDigits(const char* digits) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (digits == nullptr) return ESP_ERR_INVALID_ARG;
    // 5x7 digit glyphs, one byte per row, bit 4 = leftmost column.
    static constexpr uint8_t kFont[10][7] = {
        {0x0e, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0e}, {0x04, 0x0c, 0x04, 0x04, 0x04, 0x04, 0x0e},
        {0x0e, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1f}, {0x1f, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0e},
        {0x02, 0x06, 0x0a, 0x12, 0x1f, 0x02, 0x02}, {0x1f, 0x10, 0x1e, 0x01, 0x01, 0x11, 0x0e},
        {0x06, 0x08, 0x10, 0x1e, 0x11, 0x11, 0x0e}, {0x1f, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08},
        {0x0e, 0x11, 0x11, 0x0e, 0x11, 0x11, 0x0e}, {0x0e, 0x11, 0x11, 0x0f, 0x01, 0x02, 0x0c},
    };
    constexpr int kScale = 3;
    constexpr int kAdvance = 6 * kScale;  // 5 columns + 1 gap
    const int count = static_cast<int>(strlen(digits));
    const int width = count * kAdvance - kScale;
    if (width > kWidth) return ESP_ERR_INVALID_ARG;
    const int left = (kWidth - width) / 2;
    const int top = (kHeight - 7 * kScale) / 2;
    framebuffer_.fill(0);
    for (int i = 0; i < count; ++i) {
        if (digits[i] < '0' || digits[i] > '9') return ESP_ERR_INVALID_ARG;
        const uint8_t* glyph = kFont[digits[i] - '0'];
        for (int row = 0; row < 7; ++row) {
            for (int column = 0; column < 5; ++column) {
                if ((glyph[row] & (0x10U >> column)) == 0) continue;
                for (int dy = 0; dy < kScale; ++dy) {
                    for (int dx = 0; dx < kScale; ++dx) {
                        const int x = left + i * kAdvance + column * kScale + dx;
                        const int y = top + row * kScale + dy;
                        framebuffer_[(y / 8) * kWidth + x] |= static_cast<uint8_t>(1U << (y & 7));
                    }
                }
            }
        }
    }
    return Flush();
}

esp_err_t OledDisplay::DrawImage2CppBitmap(const uint8_t* bitmap) {
    if (!ready_) return ESP_ERR_INVALID_STATE;
    if (bitmap == nullptr) return ESP_ERR_INVALID_ARG;
    framebuffer_.fill(0);
    // Existing face assets are image2cpp/Adafruit-GFX row-major, MSB first.
    // SSD1306 RAM is page-major with eight vertical pixels in each byte.
    for (int y = 0; y < kHeight; ++y) {
        for (int x = 0; x < kWidth; ++x) {
            const uint8_t source = bitmap[y * (kWidth / 8) + x / 8];
            if ((source & (0x80U >> (x & 7))) != 0) {
                framebuffer_[(y / 8) * kWidth + x] |= static_cast<uint8_t>(1U << (y & 7));
            }
        }
    }
    return Flush();
}

}  // namespace sesame
