# Sesame 电源板 rev A

> [!WARNING]
> **电路已通过 ERC、DRC 和原理图与 PCB 一致性检查，但没有实物验证，也还没做机身干涉检查。** 这块 65×29mm 的板子叠在 PCA9685 上方放不进原版机身，要改机身模型或后续改板。打板前必须确认 SuperMini 排距。

全部用成品模块和直插元件，只打板、用烙铁自己焊。硬件版本：ESP32-S3 SuperMini + PCA9685 + ESP32-CAM + 1.3 寸 ST7789 彩屏 + 2S 7.4V 电池。

<img src="docs/annotated.png" alt="电源板正反面标注图" width="80%">

<img src="docs/render-iso.png" alt="电源板 3D 渲染" width="80%">

原理图见 [docs/schematic.pdf](docs/schematic.pdf)，采购清单见 [bom.csv](bom.csv)，打板文件在 [production/](production/)。图里的模块是简化模型，只表示大概位置和大小。

## 电源结构

```text
电池 XH2.54 → 7A 保险丝 → 防反接 MOS ─┬─ 充电模块（USB-C 5V 输入，开关关着也能充）
                                     └─ 船型开关 ─┬─ Mini560 5V ─→ PCA9685 V+（舵机）
                                                  ├─ MP1584 5V ─┬→ ESP32-CAM 5V
                                                  │             └→ 1N5819 → SuperMini 5V
                                                  └─ 100k/33k 分压 → SuperMini GPIO1
SuperMini 3V3 → 彩屏 VCC、PCA9685 VCC
```

大电流路径（电池、开关、舵机 5V、舵机 GND）走 1.6～2mm 宽线，按 IPC-2221 估算，2mm 的 1oz 外层线在 5A 时温升约 20°C。GND 由两面铺铜连接。

## 接线

所有 GND 必须共地。接线前关掉开关并拔掉电池。

| 板上孔 | 接到 | 线 |
| --- | --- | --- |
| `V+` / `V-` | PCA9685 电源端子 `V+` / `GND` | 20AWG |
| `CAM+`（正面，1000uF 电容右下）/ `CAM-`（名字印在背面） | ESP32-CAM `5V` / `GND`，模块旁并 470uF + 100nF | 26AWG |
| `3V3`、`GND`、`8`、`9` | PCA9685 `VCC`、`GND`、`SDA`、`SCL` | 26AWG |
| `3V3`、`GND`、`11`、`12`、`10`、`13`、`7` | 彩屏 `VCC`、`GND`、`SCL`、`SDA`、`RES`、`DC`、`BLK` | 26AWG |
| `SW`（名字印在背面） | 船型开关两个焊片 | 20AWG |

模块用短线跳到板上的孔（焊盘位置各家不同，所以不直接落在焊盘上）：

| 模块端 | 板上孔 | 线 |
| --- | --- | --- |
| Mini560 `IN+` / `IN-` | `S+` / `S-`（背面） | 20AWG |
| Mini560 `OUT+` / `OUT-` | `OUT+` / `OUT-` | 20AWG |
| MP1584 `IN+` / `IN-` | `LI+` / `LI-`（背面，下沿） | 26AWG |
| MP1584 `OUT+` / `OUT-` | `LO+`（正面，左上角）/ 任一 `GND` | 26AWG |
| 充电模块电池输出 `+` / `-` | `CHG+` / `CHG-`（背面） | 26AWG |

## 安全

- **电池必须自带保护板。** 2 根线的电池测不到每节电芯的电压，过充、过放和不平衡都只能靠保护板。
- **充电电流要改。** IP2326 的公式是 `ICHG = 90000 / RISET`。800mAh 电池换约 220k 电阻（约 0.41A），其他容量按 0.5C 计算。
- **SuperMini 的 B+ / B- 不能接 2S 电池。** 其原理图显示 B+ 经二极管通到 5V，8.4V 会加到 LDO 和充电芯片上。
- **SuperMini 的 5V 脚直连 USB。** 所以 D1 不能省，否则插 USB 会倒灌进电源板。
- **GPIO3 不能测电池。** 它已经接了板上的 USB 检测分压，电池电压接 GPIO1。
- **关机充电。** 开机充电时负载会影响充电芯片判断充满。
- **上电顺序：** 先不焊 SuperMini，不接任何模块以外的负载；量 `V+` 和 `LO+` 都约 5V（MP1584 先调好）后，再焊 SuperMini 和接外设。
- 所有穿到背面的引脚剪到 1.5mm 以内，否则会顶到背面模块。

## 打板前还要确认

1. SuperMini 两排针的中心距（当前按引脚图估算为 15.24mm）。这个值错了板子就不能用。
2. 机身空间：按 `hardware/cad` 的模型，板子叠在 PCA9685 上方放不下，要改模型或改板。
3. 三种模块的实际尺寸（Mini560 按商品页 29×18mm，MP1584 按 22×17mm，充电模块 25×17mm 是占位值）。模块用线连接，尺寸不同不影响电路，只影响摆放。
4. Mini560 在低电量时的输出：商品页要求输入比输出高约 2V，电池低于 7V 后舵机电压可能下降，要实测。
5. 没有硬件低压关断：过放保护靠电池保护板，低电量报警要等固件实现电压检测（GPIO1，`Vbat = Vadc × 133 / 33`）。

## 文件

```text
pcb_power/
├── bom.csv            采购清单
├── production/        Gerber 压缩包（嘉立创只打板）
├── docs/              原理图 PDF、渲染图
├── kicad/             KiCad 10 工程
└── scripts/           生成脚本，连接关系都在 design.py
```

改设计后运行 `scripts/build.sh`，再运行 `scripts/export_fab.py` 重新导出打板文件（需要 KiCad 10、Java，以及 [`../pcb_ai/scripts/freerouting.jar`](../pcb_ai/scripts/freerouting.jar)）。标注图由 `scripts/annotate.py` 生成，需要 Pillow。
