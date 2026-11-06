# Sesame 电源板 rev B 交叉审查与仿真

审查日期：2026-11-05。对象：`hardware/pcb_power` 当前 65×29mm、4 层 rev B，配 ESP32-S3 SuperMini、2S PC003 电池、PCA9685 及独立摄像头。电气、电源器件和 PCB 布局分别独立复核，再与仿真结果交叉检查。

**结论：建议修订后再下单。现版存在电源路径缺陷，电容实际有效容量和电源区布局也需要调整。ERC/DRC 没有发现电气连接错误，不能据此认定该电源板已经可靠。**

本次只新增本目录的报告、检查脚本和证据；没有修改原理图、PCB、BOM、固件或生产 Gerber。未接实板，未验证舵机运动、充电安全、实际纹波、环路稳定性或温升。

## 已完成的检查

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| KiCad 10.0.6 原理图 ERC，含警告/排除项 | 0 条违规 | [erc.json](erc.json) |
| PCB DRC，重填铜皮、不保存原板，含原理图一致性 | 0 错误，29 警告；0 断网，0 一致性问题 | [drc.json](drc.json) |
| 从原理图导出网表，与设计脚本逐引脚核对 | 224 个已接网络的引脚匹配 | [schematic.net.xml](schematic.net.xml)、[simulation-results.json](simulation-results.json) |
| 当前 PCB 重新导出，与已发布生产包比较 | 10 个 Gerber、2 个钻孔文件除时间戳外一致 | [gerber-comparison.json](layout/gerber-comparison.json) |
| 原有缓启动脚本 | 成功运行；复现 README 中空载充电结果 | [原脚本](../scripts/sim_softstart.py) |
| 补充 ngspice 仿真 | 完成 29 个舵机电源工况、4 个行为充电器工况、4 个主开关热插工况 | [脚本](review_simulation.py)、[运行日志](simulation-run.log)、[结果](simulation-results.json)、[全部网表](circuits/) |
| 采购料号、原厂资料、PCB 几何 | 完成三路独立审查 | [电气](agent-electrical.md)、[电源器件](agent-regulators.md)、[布局](agent-layout.md) |

29 条 DRC 警告包括：16 条文字高度、7 条热焊盘连接不足、2 条丝印重叠、4 条丝印被阻焊开窗裁切。包含 `BAT+` 和 `V+` 等接线标识，应修正。工程还禁用了部分 ERC/DRC 检查，具体保留在 JSON 的 `ignored_checks`，所以“0 错误”不等于所有规则均被检查。

## 下单前优先处理

### 1. USB VBUS 存在电池回灌路径

位置：[design.py](../scripts/design.py) 第 149–150 行及 SuperMini 供电连接。

按本项目明确采用的“SuperMini 5V 脚直连 USB VBUS”假设，路径为：

```text
电池 → AP63200 → +5V_LOGIC → D1 → 5V_MCU → USB VBUS
```

D1 只阻止 USB 向降压输出回灌，**没有阻止电池向电脑 USB 端口供电**。外接 USB 电压较低、主机关闭及插拔时，不能依赖两路电压恰好相近。此项是拓扑问题，具体倒灌电流取决于主机和线缆。

修订应将 USB 输入和 MCU 系统供电分开，通过隔离/电源选择合流，充电器输入从隔离前的 USB VBUS 获取。由于本版使用同一个 SuperMini 5V 焊脚，可能需要修改模块连接或改用提供独立电源路径的模块；简单翻转 D1 无法同时满足全部供电要求。若实物模块内部已隔离，需要用实际模块原理图和通断测量证明，再重查充电输入来源。[ADI USB 供电应用说明](https://www.analog.com/en/resources/design-notes/new-ics-simplify-battery-charging-from-usb.html)

### 2. Q1 在带充电器的场景中不能保证电池反接隔离

位置：[design.py](../scripts/design.py) 第 60–63、155–160 行。

Q1 的源极在 VBAT，漏极在电池端，栅极下拉。这个接法可用于单纯的放电负载，但 USB 充电器能把 VBAT 拉正，再次打开 Q1，将反接电池重新接通。ADI 对此有直接的原厂说明。[ADI AN-171](https://www.analog.com/en/resources/app-notes/an-171.html)

补充仿真加入 IP2326 手册规定的低电压充电电流：低于 3.7V 为 50mA，3.7–6V 为 100mA，高于 6V 才使用 0.409A。反接时，行为模型在 VBAT 约 1.79V 维持约 50mA，Q1 耗散约 0.46W，说明仍失去隔离。另保留恒定 0.409A 的应力对照，得到约 3.8W；**这个对照不是 IP2326 实际故障功耗预测**。实际动作还受电池检测、芯片保护及电池 BMS 影响。

应采用支持充电期间反接检测和主动关断的保护拓扑，并验证 USB 先插、电池先插、断电及反接等顺序。不能只调整 Q1 的朝向，也不能依赖 7A 保险丝清除几十毫安的故障。

### 3. 降压输出电容按实际采购料号计算后不足

位置：[design.py](../scripts/design.py) 第 104–106、143–144 行；[bom_lcsc.csv](../bom_lcsc.csv) 的 C29277。

三星 CL21A226MPQNNNE 是标称 22µF/10V/0805。原厂 DC bias 典型曲线在 5.1V 下约为 **6.24µF/颗**，所以：

| 电源轨 | 标称本地输出电容 | 工作电压下典型有效容量 | 原厂参考 |
| --- | ---: | ---: | --- |
| TPS56637 / C8–C10 | 66µF | 约 18.73µF | 5V/3.3µH 推荐有效 20–100µF |
| AP63200 / C16–C17 | 44µF | 约 12.60µF | 常规建议 22–68µF |

上表尚未叠加负容差、温度和老化，因此不宜把标称容量直接代入。应换料号/封装或增加电容，并在全工作条件下核算最低有效容量。原厂曲线是典型参考，不能当作最坏值保证。[三星料号及曲线](https://product.samsungsem.com/mlcc/CL21A226MPQNNN.do)、[TI Table 4](https://www.ti.com/lit/ds/symlink/tps56637.pdf)、[Diodes 输出电容选择](https://www.diodes.com/datasheet/download/AP63200-AP63201-AP63203-AP63205.pdf)

原始曲线及插值保存在 [samsung-dc-bias.json](samsung-dc-bias.json)。另有输入 10µF/25V 电容在 8.4V 下典型仅约 2.78µF，也须按有效容量核算。

Q3 全开后，PCA9685 的 1000/2200µF 电容仍经低阻 MOS、线阻和 ESR 接入 TPS 的输出网络，超出手册表中直接推荐的组合。线阻/ESR 可能提供阻尼，**不能据此直接认定必然振荡**，但必须验证接入前后的负载阶跃、纹波及稳定性。缓启动不能替代环路验证。

### 4. 电源区需要补就近地过孔并重排回路

位置：[布局报告](agent-layout.md)、[实测几何](layout/layout_metrics.json)。

- U3 AP63200 的 GND 距最近 GND 过孔约 12.28mm；即使计入镀铜通孔，最近也约 11.50mm。
- U2 PGND 周围 7mm 内只有一个 GND 过孔；其输入电容 C4/C5 地端距最近过孔约 6.37/6.61mm。
- U2 的输出电容中心离芯片约 14–17mm。
- SW5 芯片出口存在宽 0.15mm、长约 0.647mm 的未被铺铜覆盖的窄颈；后段已有铺铜，不能把整条路径描述成 0.15mm。

顶层地仍然连通，但两层内层地没有通过足够近的过孔参与高频回流与散热。建议重排功率芯片、电感、输入/输出电容，缩短换流回路，并在功率地和去耦地端附近打孔；TPS 模拟地按原厂要求单点处理。这些几何观察构成布局风险，实际是否振铃、误保护或过热还需示波器及负载测试。[TI 布局指导 §10](https://www.ti.com/lit/ds/symlink/tps56637.pdf)、[Diodes 布局指导](https://www.diodes.com/assets/Datasheets/AP63200-AP63201-AP63203-AP63205.pdf)

![实际填充铜层重绘](layout/copper-top.png)

### 5. 缓启动的原仿真没有覆盖采购 MOS 的阈值范围

采购 C2841482 是 **UMW AO4407A**。UMW 手册给出的阈值范围为 -1.3/-1.8/-2.3V，原脚本扫的是 -1.7/-2.3/-3.0V，遗漏了更易开启的一端。[UMW 原厂手册](https://www.umw-ic.com/static/pdf/c82599e543718fd511fbfab30975c6a2.pdf)

保留原通用 MOS 模型形式，只替换阈值，并取原脚本已使用的 C26 −20%、C11 +10% 容差：

| 工况，外接 2200µF、SERVO_EN 保持低 | 启动电源峰流 | V+ 瞬态最高 |
| --- | ---: | ---: |
| 原扫描较低阈值 -1.7V，标称电容 | 约 0.103A | 小于 1mV |
| UMW -1.3V，标称电容 | 约 0.134A | 约 0.15V |
| UMW -1.3V，C26 −20% / C11 +10% | 约 0.864A | 约 0.96V |

这证明现有仿真结论依赖器件参数，不能用来保证“关断时完全不充电”。**上述值属于简化模型敏感性结果，不是实板预测精度或器件最坏值保证。** 应按实际 MOS、温度、电容误差和上电斜率重做关断裕量，或采用有明确上电/关断保证的负载开关。

## 系统边界和其余问题

| 项目 | 观察及需要的处理 |
| --- | --- |
| 电池、接插件、电流保护 | PC003 持续上限 3A，BMS 过流阈值却为 20±3A；JST XH 额定 3A。7A 保险丝和 6A 降压不能保证输入不超出 3A。需要可验证的动作电流预算、硬件限流或升级整条供电路径。原 README 已有电流警告，但电路未实现此边界。 |
| 电容不能覆盖持续堵转 | 2200µF 补 3A 缺口、容许跌 0.5V，仅约 0.37ms。8 个舵机按项目每颗 0.75A 估算，6V 电池、90% 效率、逻辑 5V/0.5A 时约需 6.14A 输入，明显超出电池持续能力；实际动作电流仍须测量。 |
| 0.41A 充电型号有手册冲突 | 标准 IP2326 的旧手册列有 0.5A 设置；后续原始手册要求小于 700mA 使用 IP2326_NPD。当前采购标准 C2832094、R23=220k，必须确认所购批次低电流规格。不能说它必然超流，也不能直接担保 0.409A。详见[电气报告](agent-electrical.md)。 |
| 开关关闭时热插电池 | Q2 的 C1 接栅漏，缺少源极上升时的栅极跟随保证。在 VBAT 上升 10µs/1ms、130µF 输入电容、100Ω 等效负载的模型中，VSW 峰值约 5.3–6.5V，可进入逻辑降压工作区。需修正启动时序。源阻抗、Q1 和线缆寄生未完整建模，日志中的大峰流不能当实板预测。 |
| 舵机开关带载线性耗散 | 2200µF、3A 电阻负载、UMW 典型阈值模型下，Q3 开通过程峰值约 4.87W，关断过程峰值约 3.66W。需按实际 MOS 的 SOA、温度及反复启停校核，不能只看全开 RDS(on)。这些脉冲不能直接与数据手册连续功耗比较并断言损坏。 |
| 关断时间定义 | 同一 3A 电阻负载模型，GPIO 拉低到 V+ 低于 0.51V 约 395ms，含外接电容放电。原脚本 115–281ms 测的是 MOS 栅源跨阈值，二者不应直接比较；轻载时 V+ 还会保持更久。 |
| 欠压阈值不是精确 6.0V | TI EN 阈值和电阻误差计算可使名义 6.0V 关断降到约 5.45V；这一估算仍用内部电流典型值。不能保证一定先于电池 BMS 5.8V 断开。若需要可靠阈值，应完整核算误差或用精度可保证的监控器。 |
| SMAJ6.0A 不是 6V 钳位 | D3 的 6V 是反向工作电压；击穿约 6.67–7.37V，指定大脉冲下最大钳位 10.3V。不能保证把舵机端限制在 6V。需验证回灌能量和实际峰值。 |
| L1 不是持续 10A 电感 | ASPI-0630LR-3R3M-T15 原厂 Irms 典型 6.5A、Isat 典型 9.5A，最大 DCR 28mΩ。6A 时仅铜损约 1W，需校核机身内温升。 |
| JP1 测试驱动值 | JP1 短接把 R14/R26 并联，实际驱动约 2.61V；原仿真用 3.4V。该模式需要按实际阻抗和 2N7002 参数复核；本轮补充脚本未声称覆盖该模式。 |
| SW_SENSE / GPIO | 名义 3.44V 不能仅因超过 3.3V 就认定损坏，但供电误差及上下电时可能不满足 VDD+0.3V 上限。建议分开充电互锁控制和 MCU 开关采样。47kΩ 限制注入电流，未证明会损坏。 |
| 电池温度 | 固定 51kΩ 禁用了 NTC，未实现电池温度反馈。PC003 充电规格为 0–45°C，密闭机身需保证这个边界。 |

电池/保护板规格来源：[拓竹 PC003](https://store.bblcdn.com/s1/default/33bd22c1f8354076a83d297de5389603/14500_7.4V_800mAh_Li-ion_Battery_%281PCS%29_-_PC003.pdf)、[JST XH](https://www.jst-mfg.com/product/index.php?lang=2&series=277)。其余每项的原厂章节、计算及行号见[电源器件报告](agent-regulators.md)和[电气报告](agent-electrical.md)。

## 仿真的解释范围

![敏感性仿真：默认关闭、带载启动、MOS 线性耗散](simulation-summary.png)

本次使用实际 ngspice 求解晶体管/RC 电路，但 MOS 是通用近似模型，未取得采购器件的官方模型；降压器是带 2ms 斜坡的理想电压源加 20mΩ 源阻抗，输出本地电容沿用原脚本的 40µF 假设，未把 DC bias 曲线做成非线性电容模型。它可以暴露被遗漏的阈值角点和供电时序问题，不能证明真实电源环路、过流打嗝、EMI、热或运动行为通过。

- 29 个舵机工况包括 16 个阈值/电容容差启动、12 个阈值/电阻负载启停，以及 1 个探索性电源重启。
- 4 个行为充电器工况是正接充电、反接停充、反接且有低压涓流、反接且假定固定 0.409A。
- 4 个 Q2 工况为 7.4/8.4V、10µs/1ms 上升，主开关始终开路。
- 探索性重启使用能强制吸收电流的理想源，**日志内约 11A 反向电流及 5.4A 重启峰值不代表 TPS56637 的实际行为**，不用于判定实板故障。
- `Q3_on_energy_J` 统计整个使能后 100–500ms 窗口，含稳态导通损耗，不是纯开通瞬间能量。`off_t10_ms` 是输出放电到 0.51V 的时间。

TI 官方 [TPS56637 瞬态模型 SLVMD48](https://www.ti.com/lit/zip/SLVMD48) 已下载核对；正文为加密 PSpice，当前 ngspice 不能直接执行。因此**完整开关控制环路仿真尚未完成**。不能用理想电压源替代后宣称完成此验证。

本轮没有发现 TPS/AP/IP 的主要芯片引脚分配错误；反馈比例 5.1V、5.06V，电池分压 2.084V、约 15ms 等待方向合理。SuperMini 排距、模块真实 USB 电源路径、机身安装和线束干涉仍需实物确认。

## 建议的修订与样板验证顺序

1. 先修 USB 电源隔离、充电期间反接保护，确认 IP2326 具体版本；不以电脑 USB 端口作为这些故障的试验电源。
2. 重选有效输出电容，调整 U2/U3 回路和地过孔，重新校核 MOS 关断裕量、热插和输入限流。
3. 更新原理图、PCB、采购表、README 及生产包后，再跑 ERC、DRC、网表、Gerber 一致性和上述仿真。
4. 样板先用带限流的台式电源及电子负载验证 6.0/7.4/8.4V 输入；示波器同时观察 VSW、两路 5V、V+、Q3 VGS 和输入电流。
5. 覆盖 1000/2200µF、开关关闭时热插、短时掉电恢复、带载启停、USB 插拔与关机主机隔离；通过后再逐步接摄像头、单舵机和整机。
6. 在最差动作、最低电池电压及反复启停下测量电池电流、纹波和元件/电池温度；在设计允许范围内验证完整充电及终止过程。电源限制、温度、机械限制都满足后，才可称硬件验证完成。

## 复现

以下命令在仓库根目录运行；所需 KiCad 版本为本机已安装的 10.0.6。原设计不会被这些命令保存覆盖。

```sh
/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli sch erc --format json --severity-all --exit-code-violations -o hardware/pcb_power/validation/erc.json hardware/pcb_power/kicad/sesame-power-board.kicad_sch
/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli pcb drc --format json --all-track-errors --schematic-parity --refill-zones --severity-all --exit-code-violations -o hardware/pcb_power/validation/drc.json hardware/pcb_power/kicad/sesame-power-board.kicad_pcb
/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli sch export netlist --format kicadxml -o hardware/pcb_power/validation/schematic.net.xml hardware/pcb_power/kicad/sesame-power-board.kicad_sch
python3 -m venv /tmp/sesame-power-validation-venv
/tmp/sesame-power-validation-venv/bin/pip install -r hardware/pcb_power/validation/requirements.txt
PYTHONDONTWRITEBYTECODE=1 /tmp/sesame-power-validation-venv/bin/python hardware/pcb_power/validation/review_simulation.py
/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/Current/bin/python3 hardware/pcb_power/validation/check_layout.py
```

DRC 因警告返回退出码 5 属于本次记录的预期结果，不能描述为“全部无警告通过”。ngspice 动态库默认取自 KiCad，可用 `NGSPICE_LIB` 指定其他安装。Python 环境实测 numpy 2.5.4、matplotlib 3.11.2。设计文件 SHA-256 保存在 `simulation-results.json`，用于识别此次审查的版本；网表、CSV 和逐工况 `.cir` 均保留供复核。
