# 电源板 rev B：降压器件、无源元件和电池约束独立复核

复核日期：2026-11-05。只读原设计；以下是手册核对和计算，不代表实板通过。主线程负责 ERC、DRC、连接一致性和 SPICE。

## 需要处理或验证的问题

### P1：实际采购的 22µF 电容在工作电压下显著降容

`scripts/design.py:104`–`106` 的 C8/C9/C10 和 `:143`–`144` 的 C16/C17，采购型号由 `bom_lcsc.csv:19` 指定为三星 CL21A226MPQNNNE。三星原厂页面公开的 `datasheetData` → `DCBias` 曲线给出典型值：

| 型号 | 偏置 | 标称容量 | 曲线典型有效容量 |
| --- | ---: | ---: | ---: |
| CL21A226MPQNNNE | 5.10V | 22µF | 6.243µF |
| CL21A226MPQNNNE | 5.06V | 22µF | 6.300µF |
| CL21A106KAYNNNE | 8.40V | 10µF | 2.775µF |
| CL10B105KA8NNNC | 4.40V | 1µF | 0.858µF |

所以 TPS 输出本地三颗合计约 **18.73µF**，还没有叠加 ±20% 容差和温度变化；TI 的 5V/3.3µH 推荐组合要求 **有效 20–100µF**。AP63200 的本地两颗合计约 **12.60µF**，小于其常规建议范围 22–68µF；不能仅凭两颗的标称 44µF 宣称满足需求。该结论是“设计余量/推荐值不满足”，并不等于证明一定振荡。

三星曲线是设计参考典型数据，不能当成最坏值保证。原始点和线性插值结果保存在 [samsung-dc-bias.json](samsung-dc-bias.json)。应按实际电压、容差、温度及老化保证最低容量，选大封装/不同料号/增加颗数，并重做环路和负载阶跃验证。

来源：[三星 22µF 原厂页面](https://product.samsungsem.com/mlcc/CL21A226MPQNNN.do)、[三星 10µF 页面](https://product.samsungsem.com/mlcc/CL21A106KAYNNN.do)、[三星 1µF 页面](https://product.samsungsem.com/mlcc/CL10B105KA8NNN.do)、[TI 手册 §8.2.2.2/Table 4，PDF p19](https://www.ti.com/lit/ds/symlink/tps56637.pdf)、[Diodes 手册 §12，PDF p14](https://www.diodes.com/datasheet/download/AP63200-AP63201-AP63203-AP63205.pdf)。

### P1/待验证：Q3 全开后，大电容仍改变 TPS56637 的输出环路

`scripts/design.py:113`–`120` 的 Q3 只在启动期间隔离 PCA9685 电容。全开以后，1000/2200µF 通过低阻 MOS、线阻和电容 ESR 接回降压输出。这个网络超出 TI 的推荐 COUT 组合；电容 ESR/线阻可能带来隔离和阻尼，因此不能据此断言必然不稳定，但必须做稳态/阶跃及环路验证。现有 `sim_softstart.py` 的理想电压源没有调节环路，无法给出这个结论。来源同上 TI §8.2.2.2。

### P1：3A 电池与 6A 舵机供电能力之间没有硬件限流边界

设计 F1 为 7A（`scripts/design.py:58`），TPS56637 输出额定 6A；文档说明电池只允许持续 3A（`README.md:93`），但电路没有按 3A 进行输入限流。

拓竹 PC003 官方规格：持续放电 3A，BMS 过流阈值却是 **20±3A**；JST XH 系列额定也是 **3A（AWG22）**。因此电池保护板或 7A 保险丝不会阻止 4–6A 的长期过载。8 个舵机按 README 每颗约 0.75A 算，输出 6A×5.1V=30.6W，在 6V 电池、90% 效率下已要求约 **5.67A**，尚未计逻辑/摄像头。

2200µF 若补偿 3A 缺口且允许跌 0.5V，`t=C·ΔV/ΔI≈0.367ms`；不能用其覆盖数十毫秒甚至持续堵转。应建立有测量依据的动作/输入电流预算，或增加硬件限流，或升级整条电池、连接器和保护路径。不能只把“6A 降压”理解为可安全持续给八个堵转舵机供电。

来源：[拓竹 PC003 官方规格](https://store.bblcdn.com/s1/default/33bd22c1f8354076a83d297de5389603/14500_7.4V_800mAh_Li-ion_Battery_%281PCS%29_-_PC003.pdf)、[JST XH 原厂规格](https://www.jst-mfg.com/product/index.php?lang=2&series=277)、[AEM FA 系列原厂规格](https://aemcomponents.media.zestyio.com/AEM-F1206FA.pdf)。

### P2：6.0V 关断 / 6.6V 启动是名义值，不能当作保证范围

R8=75kΩ、R9=16kΩ（`scripts/design.py:97`–`98`）。由 TI 手册的内部上拉电流名义值 1µA、附加迟滞电流 4µA：

```text
Vstart = VEN_rise × (1 + 75/16) − 75k × 1µA
Vstop  = VEN_fall × (1 + 75/16) − 75k × 5µA
```

按 EN 上升典型 1.18V、下降典型 1.12V，得到 6.636V / 5.995V，设计名义计算正确。EN 下降阈值最小 1.04V，对应约 **5.54V**；叠加电阻 ±1% 的方向约 **5.45V**。这低于电池 5.8±0.08V 的过放保护，因此不能保证舵机先于电池保护关断。上升阈值最大 1.26V，加电阻误差可约 **7.21V**。上述计算仍使用内部电流典型值，不构成完整保证区间。

如果要求可靠的最低电压关断，应按全部误差重算，或使用精度可保证的比较器/监控器。来源：[TI 手册 §6.5 与 §7.3.4，PDF p5/p14](https://www.ti.com/lit/ds/symlink/tps56637.pdf)。

### P2：SMAJ6.0A 不把舵机电源限制在 6V

`scripts/design.py:126` 的 D3 采购为 Littelfuse SMAJ6.0A。其 6.0V 是反向工作电压；击穿 6.67–7.37V@10mA，最大脉冲钳位 10.3V@38.8A。因此它不能保证给上限 6V 的舵机做过压钳位。它可吸收部分尖峰，但回灌能量/峰值必须与实际负载耐压匹配并测量；若确有过压，应考虑有源钳位/制动吸收/可吸收能量的路径。D2 SMAJ10A 的脉冲钳位同样不是10V，不能假定它保证保护16V输入电容。

来源：[Littelfuse 原厂 TVS 目录，SMAJ 电气表](https://www.littelfuse.com/assetdocs/tvs-diode-catalog?assetguid=5e26c1d4-63ea-4a4a-b528-cff4330cd7ff)。

### P2/文档：L1 的“10A”混淆持续温升与饱和电流

`scripts/design.py:100` / `bom.csv` 把 L1 写作 3.3µH 10A。实际采购 ASPI-0630LR-3R3M-T15 的 Abracon Rev C 手册给出 **Irms=6.5A（温升40°C典型）、Isat=9.5A典型、DCR最大28mΩ**。它并非10A持续电感。按最大DCR，6A的铜损约 **1.01W**，在小机身内必须校核温升。其6.5A额定本身未说明不能用于6A输出，但余量远低于“10A”字样暗示的值。

来源：[Abracon ASPI-0630LR 原厂手册，p1](https://abracon.com/Magnetics/power/ASPI-0630LR.pdf)。

## 核对后未发现明显选择错误的项目

- TPS56637 0.6V 反馈和 75k/10k 输出名义 5.1V；AP63200 0.8V 与 33k/6.2k 输出名义 5.058V，比例正确。
- TPS 3.3µH、500kHz 时在 8.4V 输入下纹波约 1.214App；6A输出峰值约6.61A，未达到 L1 的9.5A典型饱和点，但还需热验证。
- AP63200 使用10µH与原厂5V推荐表一致；EN 悬空允许自动启动，BST100nF正确。L2的额定2.35A/高DCR使“2A满载”温升余量偏小，应按实际摄像头/MCU负载量温度。

## 官方 TPS56637 SPICE 模型可用性

[TI 产品页](https://www.ti.com/product/TPS56637) 提供 [SLVMD48 PSpice 瞬态模型](https://www.ti.com/lit/zip/SLVMD48)。已下载并检查，`TPS56637_TRANS.lib` 包含 `$CDNENCSTART` 加密正文，无法直接由 ngspice 执行。声明模拟 UVLO、谷值限流、OVP/UVP/hiccup、PG，但不模拟温度。不能把简化的理想电压源模型声称为官方控制器仿真。

归档位于 `validation/datasheets/`，无需改动原 KiCad、BOM、Gerber 或生成脚本。
