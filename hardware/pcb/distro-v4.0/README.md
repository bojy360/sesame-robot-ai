# Sesame Distro Board V4.0

在 V3.1 外形上把舵机扩到 **10 路**（8 条腿 + 云台），舵机 PWM 改由板载 **PCA9685** 输出，引脚与现有 ESP-IDF 固件一致。电源链路仍是 USB-C PD + 电池二选一 + TPS54531 舵机 5V + SY8120 3.3V。

> [!WARNING]
> 已通过 KiCad ERC / DRC（无错误），**尚未实物验证**。第一次建议打 5 片、贴 1～2 片，按文末步骤上电。

| 正面 | 背面 |
| --- | --- |
| <img src="docs/render-top.png" alt="V4.0 正面" width="100%"> | <img src="docs/render-bottom.png" alt="V4.0 背面" width="100%"> |

原理图见 [docs/schematic.pdf](docs/schematic.pdf)。打板文件在 [production/](production/)。

## 相对 V3.1 的改动

| 项目 | V3.1 | V4.0 |
| --- | --- | --- |
| 舵机 | ESP32 GPIO 直驱 8 路 | PCA9685 驱 10 路（腿 CH0/2/…/14，云台 CH11/15） |
| 电源切换 MOS | 源极接输入（体二极管会倒灌） | 漏极接输入、源极接 VSYS |
| VSYS / 舵机陶瓷电容 | 6.3V | 25V |
| 扩展排针 | 杂项 IO | 10 针：电源集中在一头（GND 3V3 5V），IO1、IO2、IO11～IO15 按编号排；默认不贴，留孔 |
| 层数 | 2 层 | 4 层（内层 1 整层 GND） |
| 外形 | 64.9 × 28.8 mm | 约 71.5 × 32.5 mm，按 TFT130 大屏上壳内腔加大 |
| 安装孔 | 2 颗 M2（USB 端） | 4 颗 M2：USB 端 2 颗不变 + 天线前 2 颗 |
| USB / 电池座 / 元件位置 | — | 与 V3.1 相同 |

## 主要功能

- **MCU：** ESP32-S3-WROOM-1-N16R8，天线朝板子左端
- **舵机：** PCA9685（I²C `0x40`，SDA=GPIO8 / SCL=GPIO9），10 个 3P 排针 `S0`～`S9`
- **舵机电源：** TPS54531，约 5.76V / 5A，仅电池或 PD 协商后的系统电源供电
- **逻辑电源：** SY8120B1，3.3V
- **USB-C：** CH224K 诱骗 12V；与电池经 LTC4416 + 双 P-MOS 二选一
- **电池：** XH2.54 2P + 外接电源开关焊盘
- **扩展：** I2C 的 4P XH（SDA=GPIO8 / SCL=GPIO9，和 PCA9685 同一条总线）；10 针扩展排针（默认不贴，留孔）

### 舵机排针（从左到右）

| 位号 | 关节 | PCA9685 通道 |
| --- | --- | --- |
| S0～S7 | R1 R2 L1 L2 R4 R3 L3 L4 | CH0 2 4 6 8 10 12 14 |
| S8 / S9 | PAN / TILT | CH11 / CH15 |

每个排针：靠板边 = GND，中间 = 5.76V，靠模组 = 信号。

### 扩展排针 U6（从左到右）

`GND` · `3V3` · `5V` · `IO1` · `IO2` · `IO11` · `IO12` · `IO13` · `IO14` · `IO15`

1 脚 `GND` 是方焊盘。`5V` 是舵机那一路电源（约 5.76V），和舵机共用，接 5V 外设可以，别接对电源干净度要求高的东西。默认不贴排针（DNP），要用时自己焊排针或直接焊线。

7 针 SPI 屏（SSD1306 OLED / ST7789 TFT，`firmware/espidf` 的接法）不能再直接插，用杜邦线这样接：

| 屏 | `GND` | `VCC` | `D0` / `SCL` | `D1` / `SDA` | `RES` | `DC` | `CS` / `BLK` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| U6 | `GND` | `3V3` | `IO11` | `IO12` | `IO15` | `IO14` | `IO13` |

## 安装

板子平放在内框架（[Internal-Frame-v121](../../printing/stl/Internal-Frame-v121.stl)）顶面，装在 [TFT130 大屏上壳](../../printing/stl/top-covers/Top-Cover-No-Ears-TFT130-v100.stl)里面，用 4 颗 M2 自攻螺丝（M2×5 或 M2×6，头径不超过 4mm）拧到内框架上：

| 孔 | 位置 | 内框架上的底孔 |
| --- | --- | --- |
| MH1 / MH2 | USB 端，靠 BOOT / RST 按键 | 现成的 Ø1.75 孔 |
| MH3 / MH4 | 天线前面加出来的那条板子的两角 | 没有，要自己钻 Ø1.6、深 5mm 左右（那里是 9mm 厚的实心） |

钻 MH3 / MH4 底孔最省事的办法：先用 MH1 / MH2 把板子拧上，再拿 Ø1.6 钻头从板子的孔里往下点个位置。MH3 正对天线前端，金属螺丝可能让信号变差一点，介意就换尼龙螺丝。

板框四边离上壳内壁和四角螺丝柱各留 0.4mm，天线前端离屏幕模组背面约 1.7mm。现有元件贴着板边，除了天线前那条，其余三边加出来的 1.5～2mm 放不下螺丝头。

## 文件

```text
distro-v4.0/
├── production/     Gerber、bom_jlc.csv、cpl_jlc.csv、bom_all.csv
├── docs/           原理图 PDF、3D 渲染
├── kicad/          KiCad 10 工程（双击 sesame-distro-v4.kicad_pro）
└── scripts/        最初生成板子用的脚本，已不再维护（见“改设计”）
```

## 下单（嘉立创）

1. 上传 `production/Gerber_Sesame-Distro-Board-V4.0.zip`：4 层、1.6mm、默认叠层。
2. SMT 选**单面（顶面）**，上传 `bom_jlc.csv` 和 `cpl_jlc.csv`。
3. 自己焊：`S0`～`S9` 排针、`CN1` 电池座、`JST1`、`C1` 电解电容；开关线焊到 `H3`/`H4`。`U6` 扩展排针默认不贴，要用再焊。

核对方向：ESP32 天线朝左；所有 IC 1 脚对准丝印；`C1` 正极朝丝印 `+`；USB-C 开口朝板外。

## 上电

1. 不上电量短路：电池正、`5V_SERVO`、`3V3` 对 GND 都不能通。
2. 只插 USB：LED 亮，电脑能识别；再烧录固件。
3. 接电池、开开关、不插舵机：舵机排针中间脚约 5.7～5.8V。
4. 先插 1 个舵机，再加到 10 个。

## 改设计

以 `kicad/` 里的 KiCad 工程为准，直接在 KiCad 里改，或者让 AI 通过 AIMech 改：

- 用 AIMech 打开这个 PCB 工程，会按工程打开 KiCad（PCB 编辑器和原理图编辑器在同一个 KiCad 里），并和 AIMech 实时联动。
- 改了原理图（换脚、改网络、改元件属性），在 PCB 编辑器里用“工具 → 从原理图更新 PCB”同步，再补走线、跑 DRC。
- 布线、丝印、元件属性这些可以让 AI 通过 AIMech 的 MCP 工具改（`pcb_objects`、`pcb_edit`、`pcb_autoroute`），改前改后自动对比 DRC，可以撤销。

> [!WARNING]
> `scripts/` 是最初生成板子用的（`build.sh` → `design.py` 等），之后的改动只在 KiCad 文件里：按功能区印的丝印、`U6` 换脚并改成不贴、删掉压在丝印下的缝合过孔等。**不要再运行 `build.sh`**，它会重新生成原理图和 PCB，把这些改动全部覆盖。

`production/` 里的 Gerber、BOM、坐标文件，以及 `docs/` 里的原理图 PDF 和渲染图，都是这些改动之前导出的。下单前用 AIMech 的“打板前质检”重新检查并生成生产文件。
