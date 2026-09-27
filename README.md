# Sesame Robot AI

> [!NOTE]
> 后续固件开发统一使用 [ESP-IDF 工程](firmware/espidf/README.md)。`firmware/sesame-firmware-main.ino` 仅作为迁移期间的 Arduino 行为参考，不再作为新增功能的开发入口。

## 材料清单

| 组件 | 数量 | 说明 |
| --- | ---: | --- |
| ESP32-S3 N16R8 | 1 | 主控制器 |
| PCA9685 16 路 PWM 舵机驱动板（Servo LLC 接口） | 1 | I²C 地址默认 `0x40` |
| 0.96 英寸 128×64 SSD1306 OLED（7 针、4SPI 模式） | 1 | 表情显示 |
| MG90S 舵机 | 1 | 单舵机测试；整机共 8 个 |
| 稳压 5V 舵机电源 | 1 | 单舵机测试建议至少 1A；8 个舵机整机至少 3A |

## PCA9685 与 OLED 接线

当前 ESP-IDF 固件使用两条相互独立的总线：PCA9685 使用 I²C，OLED 使用四线 SPI。接线前必须切断 ESP32 和舵机电源。

### PCA9685（I²C）

| PCA9685 | ESP32-S3 / 电源 | 说明 |
| --- | --- | --- |
| `VCC` | `3.3V` | PCA9685 逻辑电源 |
| `GND` | ESP32-S3 `GND` | 逻辑地 |
| `SDA` | GPIO 8 | I²C 数据 |
| `SCL` | GPIO 9 | I²C 时钟 |
| `V+` | 外部稳压 `5V +` | 仅为舵机供电 |
| 电源端子 `GND` | 外部电源负极，并连接 ESP32-S3 `GND` | 所有设备必须共地 |
| `OE` | 暂不连接 | 模块默认使能输出 |

舵机信号隔一个通道插一个，使用 PCA9685 偶数通道 `CH0`、`CH2`……`CH14`，奇数通道留空，避免插头挤在一起：

| PCA9685 通道 | 机器人关节 |
| ---: | --- |
| CH0 | R1 |
| CH2 | R2 |
| CH4 | L1 |
| CH6 | L2 |
| CH8 | R4 |
| CH10 | R3 |
| CH12 | L3 |
| CH14 | L4 |

> [!NOTE]
> 以上通道仅适用于 ESP-IDF 固件。Arduino 参考固件（`firmware/sesame-firmware-main.ino`）仍使用 `CH0`～`CH7`。

> [!IMPORTANT]
> 不要用 ESP32-S3 的 `3.3V` 引脚或 USB 端口给舵机供电。PCA9685 的 `VCC` 与舵机电源 `V+` 是两条不同的电源轨：`VCC` 接 3.3V，`V+` 接外部稳压 5V。外部 5V 电源负极、PCA9685 GND、OLED GND 和 ESP32-S3 GND 必须共地。

### SSD1306 OLED（四线 SPI）

此接线适用于当前照片中的 **7 针、128×64 SSD1306 OLED，并且背面配置为 `4SPI`**。不要把这张表用于四针 I²C OLED。

| OLED | ESP32-S3 | 说明 |
| --- | ---: | --- |
| `GND` | `GND` | 公共地 |
| `VCC` | `3.3V` | OLED 逻辑电源，不接舵机 `V+` |
| `D0` | GPIO 11 | SPI SCLK 时钟 |
| `D1` | GPIO 12 | SPI MOSI 数据 |
| `CS` | GPIO 13 | SPI 片选 |
| `DC` | GPIO 14 | 数据/命令选择 |
| `RES` | GPIO 15 | 屏幕复位 |

固件默认引脚定义位于 [`firmware/espidf/main/oled_display.hpp`](firmware/espidf/main/oled_display.hpp)。不同 ESP32-S3 开发板的引脚引出可能不同，焊接前请确认 GPIO 8、9、11～15 在所用开发板上可用且未连接其他外设。更完整的构建、烧录和测试说明见 [`firmware/espidf/README.md`](firmware/espidf/README.md)。
