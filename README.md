# Sesame Robot AI

> [!NOTE]
> 后续固件开发统一使用 [ESP-IDF 工程](firmware/espidf/README.md)。`firmware/sesame-firmware-main.ino` 仅作为迁移期间的 Arduino 行为参考，不再作为新增功能的开发入口。

## 材料清单

| 组件 | 数量 |
| --- | ---: |
| ESP32-S3 N16R8 | 1 |
| PCA9685 16 路 PWM 舵机驱动板（Servo LLC 接口） | 1 |
| MG90S 舵机 | 1 |
| 稳压 5V 舵机电源 | 1 | 单舵机测试建议至少 1A；8 个舵机整机至少 3A |

> [!IMPORTANT]
> PCA9685 的逻辑电源 `VCC` 接 ESP32-S3 的 3.3V；舵机电源接 PCA9685 的 `V+`，不要由 ESP32 的 3.3V 引脚供电。两者必须共地。当前固件以 I2C 驱动 PCA9685，默认 `GPIO 8=SDA`、`GPIO 9=SCL`，舵机先接 `CH0` 测试。
