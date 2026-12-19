# Sesame Robot AI

> [!NOTE]
> 后续固件开发统一使用 [ESP-IDF 工程](firmware/espidf/README.md)。`firmware/sesame-firmware-main.ino` 仅作为迁移期间的 Arduino 行为参考，不再作为新增功能的开发入口。

## 材料清单

| 组件 | 数量 | 说明 |
| --- | ---: | --- |
| ESP32-S3 N16R8 或 ESP32-S3 SuperMini | 1 | 主控制器，二选一，见下方「开发板与屏幕选择」 |
| PCA9685 16 路 PWM 舵机驱动板（Servo LLC 接口） | 可选 | N16R8 默认使用，SuperMini 默认直接输出 PWM |
| 0.96 英寸 128×64 SSD1306 OLED（7 针、4SPI 模式）或 1.3 英寸 240×240 ST7789 IPS 彩屏（7 针 SPI） | 1 | 表情显示，二选一 |
| OV2640 并口摄像头模块（BYDZ，18 针排针，板载晶振和补光灯） | 1 | 拍照；无 `XCLK` 引脚 |
| ESP32S3-CAM 或 AI-Thinker ESP32-CAM + 5V 降压模块（可选） | 1 | 替代上一行：摄像头作为从设备装在云台上，只走 5V/GND 两根线，见 [`firmware/espidf-cam`](firmware/espidf-cam/README.md) |
| MG90S 舵机 | 10 | 8 个腿部舵机和 2 个云台舵机 |
| 稳压 5V 舵机电源 | 1 | 单舵机测试建议至少 1A；十舵机按同时动作的峰值电流和实测压降、温升选型 |

## 开发板与屏幕选择

ESP-IDF 固件在 [`firmware/espidf/CMakeLists.txt`](firmware/espidf/CMakeLists.txt) 中选择硬件，也可在命令行覆盖（切换开发板后先执行 `idf.py fullclean`）。

| 开关 | 取值 | 硬件 |
| --- | --- | --- |
| `SESAME_BOARD` | `n16r8` | ESP32-S3 N16R8：16 MB Flash、8 MB 八线 PSRAM |
| | `supermini`（默认） | ESP32-S3 SuperMini（ESP32-S3FH4R2）：4 MB Flash、2 MB 四线 PSRAM，日志和串口命令走板载 USB 口 |
| `SESAME_DISPLAY` | `ssd1306` | 0.96 英寸 128×64 OLED |
| | `st7789`（默认） | 1.3 英寸 240×240 彩屏 |
| `SESAME_SERVO_DRIVER` | `auto`（默认） | SuperMini 用 GPIO，N16R8 用 PCA9685 |
| | `gpio` / `pca9685` | 明确选择直连（仅 SuperMini）或 PCA9685 |

每块板有自己的 `sdkconfig.<板名>`，Flash 容量、PSRAM 模式、分区表和串口控制台按板自动设置。SuperMini 只支持 ESP32-CAM 从设备摄像头（下文 OV2640 并口接线只适用于 N16R8）。详见 [`firmware/espidf/README.md`](firmware/espidf/README.md#board-and-display-selection)。

## 舵机、屏幕与摄像头接线

接线前切断 ESP32 和舵机电源。屏幕使用四线 SPI；舵机信号按所选驱动接 SuperMini 的 GPIO 或 PCA9685。

### SuperMini 直连十路舵机

这组引脚与 [Sesame Distro V4.1 Lite](hardware/pcb/distro-v4.1-lite/README.md#十路舵机信号) 一致。裸板接线请核对实物丝印，GPIO 14–18 在背面焊盘。

| 插座 | 舵机 | 信号线接到 |
| --- | --- | --- |
| S0 | R1 | GPIO 1 |
| S1 | R2 | GPIO 2 |
| S2 | L1 | GPIO 4 |
| S3 | L2 | GPIO 5 |
| S4 | R4 | GPIO 6 |
| S5 | R3 | GPIO 14 |
| S6 | L3 | GPIO 15 |
| S7 | L4 | GPIO 16 |
| S8 | PAN（云台水平） | GPIO 17 |
| S9 | TILT（云台俯仰） | GPIO 18 |

- **舵机电源**。每个舵机的电源正线接外部稳压 5V，地线回到外部电源负极。用电源母线分配电流，电源负极与 SuperMini 的 GND 共地。严禁把舵机电源接到 Mini 的 3V3、USB 或 GPIO。十路的同时动作峰值需实测，至少检查最重动作时的电压跌落和电源温升。
- **主控和屏幕**。台架上用 USB 单独给 Mini 供电，屏幕 VCC 接 Mini 的 3V3，接线见下表。脱离 USB 时可用有足够容量的稳压 5V 从独立分支给 Mini 的 5V 脚供电；裸板未确认电源隔离时，先断开这路供电再插 USB。电池电压必须先降压再进 5V 电源线。
- **信号和首测**。GPIO 输出 3.3V PWM，先接一只卸下舵臂的舵机到 GPIO 1，确认该舵机可识别 3.3V 信号。若舵机要求更高的信号电平，使用单向电平转换，严禁将 5V 加到 GPIO。烧录后在串口运行 `selftest`，再发 `R1 90` 确认舵机回中，逐路测试后再装舵臂。

S3 的 MCPWM 以 50 Hz 驱动十路舵机。直连配置不读取分配板上的电池与充电数据。烧录方法见 [ESP-IDF 固件](firmware/espidf/README.md#build-and-flash)。

### PCA9685（I²C）

使用 N16R8 默认配置或显式选择 `-DSESAME_SERVO_DRIVER=pca9685` 时，按以下方式接线。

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

摄像头云台的两个舵机插在腿部没用到的奇数通道上：

| PCA9685 通道 | 云台舵机 |
| ---: | --- |
| CH11 | 底座（水平转动） |
| CH15 | 摄像头（上下俯仰） |

云台通道、角度范围和方向可在 `idf.py menuconfig` → *Sesame robot* → *Camera gimbal* 中修改；默认俯仰限制在 45°～135°，避免摄像头撞到机身。云台舵机与腿部舵机共用 `V+` 外部 5V 电源，计算电源电流时要把它们算进去。

> [!NOTE]
> 以上通道仅适用于 ESP-IDF 固件。Arduino 参考固件（`firmware/sesame-firmware-main.ino`）仍使用 `CH0`～`CH7`。

> [!IMPORTANT]
> 不要用 ESP32-S3 的 `3.3V` 引脚或 USB 端口给舵机供电。PCA9685 的 `VCC` 与舵机电源 `V+` 是两条不同的电源轨：`VCC` 接 3.3V，`V+` 接外部稳压 5V。外部 5V 电源负极、PCA9685 GND、OLED GND 和 ESP32-S3 GND 必须共地。

### 表情屏（SSD1306 OLED 或 ST7789 彩屏，SPI）

两种屏都是 7 针 SPI 模块，引脚顺序一致：OLED 的 `CS` 与彩屏的 `BLK`（背光）位置相同、接同一个 GPIO，因此同一套线两种屏都能用。OLED 背面需配置为 `4SPI`；不要把这张表用于四针 I²C OLED。

| OLED | 彩屏 | N16R8 | SuperMini | 说明 |
| --- | --- | ---: | ---: | --- |
| `GND` | `GND` | `GND` | `GND` | 公共地 |
| `VCC` | `VCC` | `3.3V` | `3V3` | 屏幕电源，不接舵机 `V+` |
| `D0` | `SCL` | GPIO 11 | GPIO 11 | SPI 时钟 |
| `D1` | `SDA` | GPIO 12 | GPIO 12 | SPI 数据 |
| `RES` | `RES` | GPIO 15 | GPIO 10 | 屏幕复位 |
| `DC` | `DC` | GPIO 14 | GPIO 13 | 数据/命令选择 |
| `CS` | `BLK` | GPIO 13 | GPIO 7 | OLED 片选 / 彩屏背光 |

SuperMini 的屏幕信号均使用两侧排针。彩屏默认显示程序绘制的彩色动画表情（会眨眼、看向四周、切换时平滑过渡），也可在 App「机器人信息」→「屏幕」中切回原来的 128×64 单色表情（平滑放大到 240×120 并垂直居中），选择保存在机器人上。颜色、180° 旋转、反色和 SPI 时钟在 `idf.py menuconfig` → *Sesame robot* → *Display (ST7789 TFT)* 中调整。引脚定义位于 [`firmware/espidf/main/oled_display.hpp`](firmware/espidf/main/oled_display.hpp)。

### OV2640 摄像头（DVP 并口）

此接线适用于照片中丝印为 **BYDZ OV2640** 的转接板：18 针排针，板载晶振，因此**没有 `XCLK` 引脚**，ESP32-S3 不需要输出摄像头时钟。

| 摄像头板 | ESP32-S3 | 说明 |
| --- | ---: | --- |
| `3V3` | `3.3V` | 摄像头电源，**不要接 5V 或舵机 `V+`** |
| `GND` | `GND` | 公共地 |
| `SDA` | GPIO 4 | SCCB 数据（独立于 PCA9685 的 I²C） |
| `SCL` | GPIO 5 | SCCB 时钟 |
| `VS` | GPIO 6 | 帧同步 VSYNC |
| `HREF` | GPIO 7 | 行同步 |
| `PCLK` | GPIO 16 | 像素时钟 |
| `D0` | GPIO 10 | 数据位 0 |
| `D1` | GPIO 17 | 数据位 1 |
| `D2` | GPIO 18 | 数据位 2 |
| `D3` | GPIO 21 | 数据位 3 |
| `D4` | GPIO 39 | 数据位 4 |
| `D5` | GPIO 40 | 数据位 5 |
| `D6` | GPIO 41 | 数据位 6 |
| `D7` | GPIO 42 | 数据位 7 |
| `RST` | GPIO 1 | 复位，低电平有效；可选，见下文 |
| `PWDN` | GPIO 2 | 掉电，高电平休眠；可选，见下文 |
| `FLASH` | GPIO 47 | 补光灯，高电平点亮；可不接 |

- **必接 15 根**：`3V3`、`GND`、`SDA`、`SCL`、`VS`、`HREF`、`PCLK`、`D0`～`D7`。DVP 并口每个像素时钟传 8 位数据，驱动只支持 8 位并口，数据线和三根同步线都不能省。
- **可省 3 根**（最少 15 根线、13 个 GPIO）：`RST` 改接摄像头板自身的 3.3V（驱动改用 SCCB 软复位）、`PWDN` 改接 GND（摄像头常开）、`FLASH` 不接（无补光）。然后在 `idf.py menuconfig` → *Sesame robot* → *Camera optional pins* 中把对应 GPIO 设为 `-1`；未设为 `-1` 时固件会驱动该 GPIO，不要同时把它接到 3.3V 或 GND。已有 `sdkconfig` 保留旧值（默认 GPIO 1/2/47）。
- 并口信号频率较高，杜邦线尽量短（建议不超过 10～15 cm）。线过长会导致花屏、条纹或抓帧超时。
- 这些引脚已避开 N16R8 的 Flash（GPIO 26～32）和八线 PSRAM（GPIO 35～37）、启动配置引脚（GPIO 0/3/45/46）、USB（GPIO 19/20）、串口日志（GPIO 43/44），以及部分开发板用于板载 RGB 灯的 GPIO 38/48。
- 撕掉镜头上的保护膜。
- 摄像头在机器人里是倒装的，固件默认把照片旋转 180°（垂直翻转 + 水平镜像）；如需调整，在 `idf.py menuconfig` → *Sesame robot* 中修改两个翻转选项。

不同 ESP32-S3 开发板的引脚引出可能不同，焊接前请确认 GPIO 1、2、4～18、21、39～42、47 在所用开发板上可用且未连接其他外设。更完整的构建、烧录和测试说明见 [`firmware/espidf/README.md`](firmware/espidf/README.md)。

### 可选：ESP32-CAM 摄像头模块（只接电源）

不想让十几根并口线穿过云台时，可以改用一块 emakefun ESP32S3-CAM 或 AI-Thinker ESP32-CAM 作为从设备：它装在云台上，**只接 5V 和 GND**，烧录 [`firmware/espidf-cam`](firmware/espidf-cam/README.md) 固件后，由 ESP32-S3 通过加密的 ESP-NOW 下发 Wi-Fi 凭据，App 会自动改连模块的地址。S3 端在 `idf.py menuconfig` → *Sesame robot* → *Camera* 中切换，两块板要填同一个配对密钥。此时上表的 OV2640 接线全部不需要，两种方案二选一。

> [!IMPORTANT]
> ESP32-CAM 要用**独立的 5V 降压模块**供电（不要和舵机共用），从 `5V` 引脚接入，并在模块旁边并联 470 µF + 0.1 µF 电容；所有 GND 必须共地。完整接线、配对和验证步骤见 [`firmware/espidf-cam/README.md`](firmware/espidf-cam/README.md)。该方案尚未在实际硬件上验证。
