# Sesame AI 主板（rev B，65×29mm）

一块板替代 ESP32-S3 开发板 + PCA9685 模块 + 降压模块 + 洞洞板飞线，尺寸和原版 Distro Board V3.1 一样（65×29mm），**装进原版机身，不用改 3D 打印件**。摄像头改用独立的 ESP32-CAM（ESP-NOW 无线连接），主板给它提供一路单独的 5V 电源。

> [!WARNING]
> rev B 已通过 KiCad 的 ERC/DRC 检查（0 错误、0 未连接），也做过机身 3D 干涉检查，但**还没有实物验证**。第一次建议打 5 片、贴 2 片，按第 6 节逐步上电测试。

<img src="docs/render-iso.png" alt="主板 3D 渲染" width="80%">

| 正面 | 底面（翻过来看，左右镜像） |
| --- | --- |
| <img src="docs/render-top.png" width="100%"> | <img src="docs/render-bottom.png" width="100%"> |

## 1. 这块板有什么

| 功能 | 器件 | 说明 |
| --- | --- | --- |
| 主控 | ESP32-S3-WROOM-1-N16R8（正面） | 天线朝机器人前方；USB-C 直接烧录 |
| 舵机 PWM | PCA9685PW（正面） | I²C 地址 `0x40`，10 路舵机排针 |
| 舵机电源 | TPS56637，5.1V / 6A（正面） | **只由电池供电**；USB 不给舵机供电 |
| 逻辑电源 | AP63200，3.3V / 2A（底面） | 电池或 USB 任一有电即工作 |
| ESP32-CAM 电源 | AP63200，5.06V / 2A（底面） | 和舵机电源分开，减少干扰 |
| 电池输入 | XH2.54 2P + P-MOS 防反接 | 2S 7.4V 锂电 |
| 电量检测 | 100k/33k 分压 → GPIO3 | 8.4V 满电时 ADC 约 2.08V |
| 姿态传感器 | QMI8658A（底面） | I²C 地址 `0x6B`，中断接 GPIO38 |
| 指示灯 | 红灯=3.3V 电源，绿灯=GPIO48（底面） | |
| USB-C | 底面 | 正好对准上盖后壁的 USB 开口 |

- 尺寸 **65×29mm**，4 层板 1.6mm，双面贴片。四角 4 个 Ø2.2 孔对准机身框架上的 Ø1.75 自攻孔。
- 安装：每个孔下面垫 **3.5mm 尼龙隔离柱**，用 M2 自攻螺丝拧进框架。底面元件和 USB-C 就在这 3.5mm 空间里。
- 层叠：顶层信号 / 内层 1 整片 GND / 内层 2 电源（ESP32 一端和 PCA9685 中间是 3.3V，其余是舵机 5V）/ 底层信号。

### 引脚分配（I²C、OLED 与现有 ESP-IDF 固件一致）

| 功能 | GPIO |
| --- | --- |
| PCA9685 + IMU（I²C） | SDA=8，SCL=9 |
| OLED（SPI） | SCK=11，MOSI=12，CS=13，DC=14，RES=15 |
| 电池电压 | GPIO3（ADC1） |
| IMU 中断 | GPIO38 |
| 状态灯 | GPIO48（高电平亮） |
| USB | D-=19，D+=20 |

原来的 DVP 摄像头引脚（GPIO1、2、4~7、10、16~18、21、39~42、47）在这块板上空着。固件需要在 `idf.py menuconfig` → *Sesame robot* → *Camera* 里选 ESP32-CAM（远程）模式。

### 舵机排针

通道号和现有固件一样，不用改固件。两排排针按 PCA9685 的两排引脚分配，所以**不是**按左右腿分的，插舵机时按下表（底面丝印也印了名字）：

| 位置 | 从 ESP32 一侧往后数第 1~5 个 |
| --- | --- |
| A 排（板子一侧，丝印 A） | TILT(CH15)、L4(CH14)、L3(CH12)、PAN(CH11)、R3(CH10) |
| B 排（另一侧，丝印 B） | R1(CH0)、R2(CH2)、L1(CH4)、L2(CH6)、R4(CH8) |

每个排针 3 个脚：方焊盘（靠板子中间）= 信号（舵机橙线），中间 = +5V（红线），靠板边 = GND（棕线）。

## 2. 文件说明

```text
pcb_ai/
├── production/                        ← 打板就用这里的文件
│   ├── Gerber_Sesame-AI-Board-revB.zip   上传嘉立创打板（Gerber + 钻孔 + 下单说明）
│   ├── bom_jlc.csv                       贴片 BOM（嘉立创顺便贴片时上传）
│   ├── cpl_jlc.csv                       贴片坐标（顶面 + 底面）
│   └── bom_all.csv                       全部元件清单（含自己焊的排针、电池座）
├── kicad/                             KiCad 10 工程（双击 .kicad_pro 打开）
├── docs/                              原理图 PDF、3D 渲染图
└── scripts/                           生成脚本（改设计用，见第 7 节）
```

## 3. 用 KiCad 看板子（可选）

1. 安装 [KiCad](https://www.kicad.org/download/) 10，打开 `kicad/sesame-ai-board.kicad_pro`。
2. 原理图：每个虚线框是一个功能模块，名字相同的网络标签是连在一起的。也可以直接看 [docs/schematic.pdf](docs/schematic.pdf)。
3. PCB：`Alt+3`（Mac：`Option+3`）看 3D；菜单“检查 → 设计规则检查”应为 0 错误、0 未连接。剩下的丝印警告不影响功能，导出时已自动去掉压在焊盘上的丝印。

## 4. 在嘉立创下单

### 4.1 只打板

上传 `production/Gerber_Sesame-AI-Board-revB.zip`，确认：

| 参数 | 选择 |
| --- | --- |
| 层数 | **4 层** |
| 尺寸 | 自动识别为 65×29mm |
| 板厚 | 1.6mm |
| 叠层 | 默认（JLC04161H-7628） |
| 外层/内层铜厚 | 1oz / 0.5oz |
| 最小孔径/线宽 | 0.2mm / 0.1mm |

### 4.2 打板 + 贴片

1. 打开“SMT 贴片”，贴片面选 **双面**（顶面 14 个、底面 55 个元件），贴片数量选 2。
2. 上传 `bom_jlc.csv` 和 `cpl_jlc.csv`，确认 34 行物料都匹配、有库存（缺货就在该行换同参数替代料）。
3. **逐个核对贴片预览里有方向的元件**：ESP32 天线朝板子前端（远离 USB）；所有 IC 的 1 脚圆点对准丝印标记；电解电容 C11 的 `+`；二极管 D1、D2 和指示灯 D3、D4 的负极；USB-C 开口朝板外。方向不对就在网页上旋转修正。

### 4.3 自己焊的插件

| 位号 | 零件 |
| --- | --- |
| J10~J19 | 2.54mm 直排针，剪成 10 段 3P |
| J1 | XH2.54 2P 立式座（立创 C158012） |
| J5 | 2.54mm 排针 1×2，或直接焊 ESP32-CAM 的 5V/GND 线 |
| J6 | OLED：直接焊 7 根线，或焊排针 |
| J2 | 船型开关的两根线直接焊进孔 |

焊完后**把背面露出的引脚剪到 2.5mm 以内**，否则会顶到 3.5mm 隔离柱下面的框架。

## 5. 接线

| 接口 | 接什么 | 注意 |
| --- | --- | --- |
| J1 | 2S 7.4V 电池 | **丝印 `BAT+` 那边是正极，先用万用表确认电池插头极性**。接反时 Q1 会切断电源 |
| J2 | 船型开关 | 不装开关就用粗导线短接 |
| J5 | ESP32-CAM 的 5V、GND | 丝印 `CAM +  -`；模块端再并一颗 470µF 电容 |
| J6 | OLED（7 针 SSD1306，4SPI） | 顺序 GND、VCC、D0、D1、RES、DC、CS |
| J10~J19 | 舵机 | 见第 1 节舵机表 |
| USB-C | 电脑 | 烧录调试；舵机必须用电池 |

## 6. 拿到板子后怎么上电测试

1. 目检：元件齐全、无明显连锡、方向正确。
2. 测短路（不上电）：黑表笔接 TP4（GND），红表笔分别点 TP1（电池）、TP2（舵机 5V）、TP3（3.3V）、TP5（摄像头 5V），都不能蜂鸣。测试点在底面。
3. 只插 USB：红灯亮，TP3 = 3.2~3.35V，电脑能识别 USB 设备。
4. 烧录固件（[firmware/espidf/README.md](../../firmware/espidf/README.md)）。连不上就按住 BOOT 点一下 RST 再烧（按键在底面）。
5. 接电池、开开关（不接舵机）：TP2 = 5.0~5.2V，TP5 = 4.9~5.1V。
6. 先接 1 个舵机试，再逐个加到 10 个；最后接 OLED 和 ESP32-CAM。

## 7. 修改设计

原理图和 PCB 都由 [scripts/design.py](scripts/design.py) 生成。改完运行：

```bash
hardware/pcb_ai/scripts/build.sh
```

需要 KiCad 10、Java 17+、[Freerouting](https://github.com/freerouting/freerouting/releases) jar（放在 `scripts/freerouting.jar`）。自动布线每次结果不同，可能剩 1~2 根线要像 `gen_pcb.py` 里 `power_copper()` 那样手工补过孔。机身干涉检查：先 `fit_boxes.py`（KiCad Python），再 `fit_check.py`（需要 `pip install cadquery-ocp`）。

## 8. 已知限制

- 未实物验证。
- 固件还没用到电池电压检测、IMU 和状态灯。
- 指示灯、按键在底面，装进机身后看不到也按不到（烧录失败时需要拆下来按 BOOT）。
- 不带电池充电，继续用原来的 2S 充电器。
