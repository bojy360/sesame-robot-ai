> 2026-11-15：按用户要求，最新电气修改、原理图、PCB、工程规则、本地库和 BOM 已统一到 `kicad/sesame-distro-v4.1.*`；AIMech 仅保留「Sesame Distro V4.1（电池供电 / USB仅数据）」。旧草案已移到废纸篓。最新设计包含背面相机电源与 C11/C14 换面；下文旧版全正面和双路降压说明为历史，当前设计以源文件及[实施记录](evidence/electrical-draft/README.md)为准。旧生产包位于 evidence，仅作历史资料，不能用于当前版本下单。历史验证记录保留，不表示当前电路功能或实物验证通过。

# Sesame Distro V4.1

V4.0 当前 KiCad 工程的独立派生版。设计目标：2S 电池独立供电，USB-C 仅用于 ESP32-S3 的烧录与数据，不为主板供电，不给电池充电。V4.0 保留不改。

源文件：[KiCad 工程](kicad/sesame-distro-v4.1.kicad_pro)、[原理图](kicad/sesame-distro-v4.1.kicad_sch)、[PCB](kicad/sesame-distro-v4.1.kicad_pcb)。现有 KiCad 文件是设计源，不可用 V4.0 的旧生成脚本覆盖。

## 供电与接线

- 电池：有保护的 2S 锂电池，满充 8.4V；电池、线束及开关必须满足实际负载。
- 电源路径：CN1（XH2.54 电池输入）→ F1 → VBAT → R24 → VSYS → 逻辑、舵机和相机三路降压。
- 电池直接插入 CN1 供电，不需要外接开关。H3/H4 两个 SW 接线孔已删除；CN1 的 1 脚为电池正极、2 脚为 GND，插接前用万用表确认线束极性。其他外部接口、安装孔和 GPIO 扩展口保留。
- 烧录时必须接电池。首次烧录拔掉舵机，避免动作；仅插 USB 时主板不会启动。
- 电池拔下，用与该 2S 电池匹配、具有正确终止电压和均衡/保护安排的外置充电器充电；不能把普通 USB 5V 线直接接电池。
- 摄像头通过 CN2 供电。烧录摄像头模块时先断开 CN2，避免其模块 USB 与主板供电并联。

## 电路变更

移除 U9、L2、R16～R21、C21、C22、C24、C31～C34、D4，共 16 个元件。删除 BQ25798 充电及其 USB→VSYS 旁路。

保留 USB-C 的 CC 下拉 R22/R23、VBUS 保护 D3、数据保护 U10 和 VBUS 去耦 C_MUX3。VBUS 不再接主板电源。

C25～C28 改作 VSYS 输入去耦；C29/C30 保留在电池输入。保守保留去耦，避免单纯减少数量导致输入瞬态变差。

新增 U11（INA226AIDGSR）、R24（10mΩ、1%、至少1W、2512）、C35（100nF、50V、X7R；手焊改版为0603），保留原有电池电压/电流检测能力，不占扩展 GPIO。加上移除 H3/H4，较 V4.0 净减少 15 个元件。A1 接 GND、A0 接 3V3，地址 0x41，与 PCA9685 的 0x40 区分。

R24 在保险丝后测整机电流。3A 时压降 30mV、耗散 90mW；5A 时 50mV、250mW。INA226 不负责硬件限流或短路切断。F1 沿用 V4.0 规格，不能以 5A 保险丝代替电池/开关的 3A 连续额定限制。

元件依据：[TI INA226 数据手册](https://www.ti.com/lit/ds/symlink/ina226.pdf)。新器件采购编码需按精确型号与封装核对，未猜填商城编号。

## 布局原则

保留接口和机械配合，移除右侧充电开关电源区域；电池大电流路径与开关回路使用宽铜，采样电阻独立引出 Kelvin 测量线，原版所有元件均放正面（当前版已采用背面相机电源，C11/C14换面）。R24 与 U11 在原充电区域并排竖放，C35 放在 U11 上方；C25、C28、C29 移到原充电阻容腾出的位置。外部接口、板框和安装孔保持原位。USB 数据线路保留原有布局，不能用电源铺铜跨接 VBUS 与 VSYS。射频天线禁布区与原有地参考层保留。

## 固件兼容与验证边界

本次已适配 ESP-IDF 的 PowerMonitor：自动识别 V4.0 的 BQ25798（0x6B）或 V4.1 的 INA226（0x41），无需手动换引脚。V4.1 驱动：配置两串电池；读取 INA226 总线电压和分流电压；10mΩ 下分流原始值乘 0.25mA，向上层按“放电负数”转换。USB 字段不能再代表插线检测（VBUS 未接 MCU 检测脚），应解释为 USB 供电状态，V4.1 恒为 false；充电状态恒为 None。必须烧录本次适配后的固件；旧固件不支持 INA226，也不会获得低电量保护。驱动沿用现有低电量停舵机逻辑，并检查芯片身份、转换完成及异常读数。

ERC/DRC/网表一致性仅验证设计文件的规则与连接。上电启动、插拔、负载跃变、实际温升、舵机堵转及 USB 枚举需要首板实测；不能以平均直流模型宣称这些已验证。新电路不能复用 V4.0 的电气模型和放行结果。

## 改版前全正面布局检查（历史）

以下是移除 SW 孔及放大阻容之前的历史检查，不能作为当前改版的放行依据。原布局已将全部 77 个元件放在正面，并完成布线。KiCad ERC 通过；DRC 为 0 错误、0 未连接、0 警告；原理图与 PCB 一致。质检 1.1～2.6 均通过，接口、板框和安装孔保持原位，V4.0 原理图和 PCB 哈希未改变。报告见 `reports/all-top-drc.json`、`reports/all-top-qc.json`、`reports/all-top-invariants.json`；预览见 `reports/all-top.png`。综合报告的 `readyToOrder` 仍为 false：电气模型及整机功能尚未完整验证，生产文件反查尚未完成，不能由布线通过推定整机可以投产。

## 手焊封装改版（布线完成，未放行）

按用户要求删除 H3/H4 和 SW 丝印，电池直接经 CN1、F1、R24 供电。RGB 状态灯、Q3/Q4/Q5 与限流电阻向板内收。全部 27 个 0402 阻容改用 0603；C26 从 0603 放大为 0805，其余原有 0603 保留。容量、阻值及电路功能不变。板框、安装孔和外部接口位置保留。

原0402采购料号不适用于新焊盘，已在 `.bom.json` 更新为与新焊盘匹配的精确商品编号和厂家型号，并核对名义数值、耐压、精度、温漂、介质及功率；工作电压下有效容量仍需单独验证，不能直接使用改版前的购买清单。C26 沿用本板 C12/C13 的 0805 型号 CL21A106KAYNNNE（10µF/25V/±10%/X5R）。

改版前完整工程备份：`archive/before-hand-solder-20261114-195742/`。当前 KiCad ERC 为 0 违规，DRC 为 0 错误、0 未连接、23 条警告；警告以热焊盘连接为主，另有遗留悬空支线。本次没有确认或豁免这些警告。采购型号与名义规格记录已核对通过，载流/温升及电源动态等功能验证尚未完成，未放行打板；历史仿真与质检结果不代表本改版已通过。

本次报告：[变更清单](reports/hand-solder-changes.json)、[DRC](reports/hand-solder-drc.json)、[ERC](reports/hand-solder-erc.json)、[接口与电路校核](reports/hand-solder-invariants.json)、[预览](reports/hand-solder-preview.png)。R5 使用本地 `R_0603_1608Metric_NoSilk`：焊盘与标准0603一致，只省略会压到按键丝印的外框；原理图与PCB均引用该封装。

## 物料一致性质检修复

4.6 复检通过：70 个实物元件，0 项记录冲突。补齐27个0603阻容的新商品编号与厂家型号，清理C26残留的旧0603资料并与0805的CL21A106KAYNNNE/C15850统一。没有改动PCB布局、原理图或电路值。

核对记录：[逐项替代资料](reports/qc46-material-repairs.json)、[4.6复检报告](reports/qc46-materials-verified.json)。C1591 的国内库存接口返回起购量异常，不能据库存数量宣称可直接采购，起购量与步进需在商城确认。物料记录通过不代替贴装旋转、有效容量、电气功能或整板生产放行。


## 整板对齐整理（2026-11-15）

按用户确认的范围整理整板，共调整 43 个封装（其中 35 个阻容），保留外部接口、板框、安装孔和手焊大封装成果。左侧六个阻容统一 X=128.3 mm、间距 1.65 mm；顶部四个电容共用 Y=109.4 mm；Q3/Q4/Q5 同方向、同列、间距 2.35 mm；底部四个电容形成两列两行。U3/U4 共用中心线，其他区域按电路分组对齐。PWM 芯片保持原位置，去耦电容按芯片中心布置，避免为几何对称破坏密集扇出。

对受移动影响的走线做局部避让、补线和地铜缝合，保留主电源原线宽；清除旧的悬空支线。最终 ERC 0 违规，DRC 0 错误、0 未连接、17 条热焊盘连接警告（改前为 18 条热焊盘及 5 条悬空支线警告）；实际封装 courtyard 无重叠。原理图一致、外部接口/安装孔位置校核通过，V4.0 文件未改。物料一致性质检 4.6 仍通过：70 个实物元件，0 项记录冲突。

17 条热焊盘警告没有被确认或豁免；LED3 的丝印 1 脚标记仍待补齐。电气模型仍为草稿，未完成整机功能、瞬态、温升或 USB 枚举验证，本轮没有制造放行或生成新的生产包。

备份：`archive/before-alignment-20261115-075456/`。本轮记录：[布局变更与对齐坐标](reports/alignment-changes.json)、[DRC](reports/alignment-drc.json)、[ERC](reports/alignment-erc.json)、[接口与电路校核](reports/alignment-invariants.json)、[综合质检](reports/alignment-qc.json)、[整板预览](reports/aligned-layout-top.png)。


## RST 按钮下方间距调整

按用户圈选要求，将 R5/R6/R13 及其下方的 R15/R7/R1 统一下移 0.7 mm，保留行列和方向。上排阻容与 RST 的 courtyard 垂直边界间距由约 0.02 mm 增至 0.72 mm；全板 courtyard 无重叠。局部走线及地铜连接已修整，DRC 0 错误、0 未连接，保留原有 17 条热焊盘警告；原理图一致性及外部接口/安装孔校核通过。本轮未作生产放行。记录见 `reports/button-spacing-changes.json`、`reports/button-spacing-drc.json`、`reports/button-spacing-invariants.json`，预览为 `reports/button-spacing-preview.png`。


## 打板前质检修复（电气修改前）

原 17 条热焊盘警告已实际修复，最终 DRC 0 错误、0 警告、0 未连接。补足地铜热连接并清理冗余线段，LED3 已增加 1 脚丝印圆点。ERC、原理图一致性、工艺、铺铜、丝印、极性标记及 70 个实物元件的物料一致性检查通过；元件排列、按钮间距和接口/安装孔保持不变。没有豁免警告或更改 DRC 检查规则。

生产文件已导出至 `production/preflight-20261115-final/`：制造文件（5.2）与贴装文件（5.4）分别反查通过，`readyForBareBoard=true`、`readyForAssembly=true`；整板功能验证未完成，`electricalFunctionVerified=false`、`readyToOrder=false`，未提交订单。自动电源分析为子电路平均直流近似，反馈设定约 5.760V/3.318V，不代表独立需求确认、瞬态、实物温升或固件验证。工厂最终 CAM/贴装预览仍待核对。

详见 [本轮说明](reports/preflight-summary.md)、[综合质检](reports/preflight-qc.json)、[DRC](reports/preflight-drc.json)、[预览](reports/preflight-preview.png)。前文 17 条警告及 LED3 缺标记的记录均为本轮修复之前的历史状态。


## 电气仿真与电源修正

R2改为57.6kΩ、0.1%，舵机电源目标5.408V。VSYS和3V3铜路加强，元件位置、外部接口、板框、安装孔及焊盘网络不变。声明负载预算下九个平均直流工况的电压与电池电流判据通过，DRC为0错误、0警告、0未连接；综合电气功能仍未完整验证，瞬态模型兼容性、真实舵机负载、有效容量及数字时序不能由该结果证明。当前负载预算为十路舵机合计1.8A、相机0.5A及约0.63A逻辑负载，电池最大连续3A；不保证十路同时堵转。

详见[电气验证报告](reports/electrical-validation.md)和[结构化结果](reports/electrical-validation.json)。上面的5.760V以及旧生产包属于修改前历史状态。

当前电气修正版本的制造与贴装文件为`production/electrical-revision-20261115/`，两类文件反查均通过；综合电气功能未放行。最终质检见`reports/electrical-qc.json`。


## 仿真兼容修复与分时负载复核

质检未连接引脚误报已修复，当前完成19/19个平均直流工况；工程移植TPS54531模型完成7组开关瞬态。舵机分时使用，按持续输入3A和声明的负载包络验证。PCB与本轮开始时相同，没有改元件位置或电路值。额定裕量黄色提示、3V3动态及相机最坏压降边界仍保留，整板电气功能未全部放行。

最新结果见[兼容修复与电气复核报告](reports/electrical-compatibility-validation.md)、[结构化摘要](reports/electrical-compatibility-summary.json)和[瞬态曲线](reports/transient-compatibility.png)。此前模型与报告为阶段记录；当前应用模型以同名`.sim.json`为准，开关模型采用`simulation/vendor/TPS54531_NGSPICE_COMPAT.LIB`。