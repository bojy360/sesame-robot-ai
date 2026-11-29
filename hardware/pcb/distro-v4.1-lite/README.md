# Sesame Distro V4.1 Lite 功能分区

建议做成**单面装配的模块载板**。ESP32-S3 SuperMini 正面朝上，直接贴焊在载板上。十路舵机的 PWM 由 SuperMini 直接输出。固定 5 V／3 A 成品降压板与 SuperMini 一起装在载板正面。屏幕由 SuperMini 的 3V3 输出供电。SuperMini 用加热台贴焊，降压模块、通孔接插件和肖特基二极管后装。

![Lite 载板功能分区俯视图](functional-zones.png)

## 载板分区

| 区域 | 功能和位置 |
| --- | --- |
| 主控与射频 | SuperMini 横放在载板右侧，板载 USB-C 朝小蛛尾部，对准原 V4.1 外壳窗口。模块天线朝板内，沿天线侧预留射频区域。沿用模块上的 BOOT、RESET 和状态灯。 |
| 背部 GPIO | 在 SuperMini 下方设五个无孔表贴焊盘，对接 GPIO14–18 并引到五个舵机接口。 |
| 屏幕与相机 | 屏幕接插件放在主控上方，相机接插件放在电池座左侧、主控下方。两者使用原 V4.1 的接插件规格与线序。屏幕用 3.3 V；相机口只提供 5 V/GND，视频和控制沿用无线链路。 |
| 舵机控制 | 沿板下边保留原版的 10 组舵机插座，排成一条 3×10、2.54 mm 直插排针。从外侧板边向内依次为 GND、5 V、SIG。 |
| 电源与线束 | 电池口仍在右下区，沿下边向中间稍移，给 SuperMini 让出空间。固定 5 V／3 A 降压板横向贴装在左上角，贴近十路舵机排针。VIN 朝右，5 V 输出朝左。 |

原 V4.1 板框外接尺寸为 71.537 × 32.520 mm，分区图使用原板框与四个 M2 孔中心。舵机排针沿用原 S0–S9 的排布基线及插头极性。实物插头宽度、线束弯折和插拔间距需用十个插头并排核对。在 KiCad 正面视图中，右侧是小蛛尾部。以原 USBC1 的插入轴为定位基准，按实物确定 SuperMini 母座横向位置、口沿高度和插头插拔净空，并检查模块与右侧 M2 螺丝头、上盖及电池线束的间距。

模块天线朝板内，图中预留天线左侧及下方空间。按实物标出各层禁铜、禁走线范围，避开线束、金属件和降压模块。若载板位于天线正下方，评估从上边缘引入局部开槽及其对板强度、接地和外壳配合的影响。现阶段用原板框作机械基准。装壳后测 BLE 和 Wi-Fi 通信距离及稳定性。

## 5 V 成品降压板贴装位

分区图按 AIMech 知识库里的固定 5 V MP1584EN 成品板预留，参考板身约 **23.6 × 18.2 mm**，总高约 **4.8 mm**。按 KiCad 正面俯视，模块板身暂放在 X 99.8–123.4、Y 100.6–118.8 mm。该位置离原舵机排针的封装外框约 1.6 mm，左上安装孔和天线侧需要结合螺丝头、焊接工具及模块实物复核净空。

模块正面朝上。若实物为两端通孔版本，用短焊针连接模块与载板，预留足以隔开背面焊锡和导体的板间距，再按实物核对各孔网络、孔距和固定方式。成品模块的内部电路型号、VIN 压差、连续电流与闭壳温升需要按实际采购件验证。[MPS MP1584 芯片资料](https://www.monolithicpower.com/en/products/power-management/switching-converters-controllers/mp1584.html)

## SuperMini 背部焊盘

- 正面贴焊使用 SuperMini 专用 KiCad 封装，两侧 18 个接点和背部五个接点均有 F.Paste 钢网开口。两侧铜焊盘为 1.4 × 2.0 mm，钢网开口约 1.20 × 1.80 mm。
- 五个背部铜焊盘均为直径 1.34 mm 的无孔表贴焊盘，钢网开口直径 1.10 mm。焊盘中心沿用参考图坐标。后续换层的过孔放在焊盘外侧并盖阻焊。先用同批模块做回流试片，复核对位、背面元件和 USB 固定脚的净空，并在未通电时检查五路导通和相邻焊点短路。加热条件按锡膏和成品开发板可承受的温度确定。
- 背部接入 GPIO14–18，负责五路舵机 PWM。GPIO33–37 可能随芯片和存储配置被占用，GPIO45/46 涉及启动配置，GPIO48 接板载灯，均暂不分配。SuperMini 背部 B+/B−、BOOST 不接入载板，尤其不能接 2S 电池。
- 定封装前核对同批次模块背面丝印、封装中心、焊垫尺寸及镜像关系，并用通断测试确认 GPIO14–18 和 5 V 路径。

## 接口与供电

| 接口 | 首版分配 |
| --- | --- |
| 电池 CN1 | 沿用 1 正、2 GND。使用带保护的 2S 电池，满充 8.4 V。触点、线束、电源开关与保险按实测峰值及连续电流定规格。 |
| 舵机 S0–S9 | 1 = GND，2 = 5 V，3 = 各路独立 3.3 V PWM。十口共用 5 V 与 GND，各 SIG 单独回到 SuperMini。 |
| 屏幕 J1 | 继续使用 7 针 ZH 1.5 mm。按 SuperMini 固件的 1–7 针顺序为 GND、3.3 V、SCLK/GPIO11、MOSI/GPIO12、RES/GPIO10、DC/GPIO13、CS 或 BLK/GPIO7。 |
| 相机 CN2 | 沿用 2 针 ZH 1.5 mm，1 = 5 V，2 = GND。相机模块单独 USB 烧录前拔下 CN2。 |

板载 5 V 降压模块从带保护的 2S 电池取电，输出直接接载板的舵机 5 V/GND 母线。母线用宽铜与低阻回流连接十个插口，主控和相机各自分支，舵机电流不经过 SuperMini 的引脚或逻辑地细线。屏幕 J1 的 2 脚经 LCD_3V3 网络接 SuperMini 的板载 3V3 输出，各电源共地。电池依靠电池包的硬件保护。铜宽、过孔、连接器和输出储能按负载、温升及压降确定。沿用[仓库的 SuperMini 屏幕接线表](../../../README.md)，首板在背光全亮且 Wi-Fi 工作时测量屏幕 3.3 V 电压、稳压器温升和主控复位情况。5 V／3 A 是整路输出的选型目标，舵机、相机和主控合计计入电流预算。需在电池最低工作电压和闭壳条件下验证输出压降、温升与瞬态负载。

SuperMini 的 USB VBUS 和侧边 5 V 脚相连。D1 采用正面平装的通孔 1N5817，阳极接舵机 5 V 母线，带色环的阴极接 SuperMini。烧录时先关闭电池开关，再插 USB。烧录完成后拔掉 USB，再打开电池开关。首板需验证电池模式下 D1 压降对主控稳压的影响，以及 USB 单供电时外设是否经信号脚反灌。[1N5817 数据手册](https://www.vishay.com/docs/88525/1n5817.pdf)

C1 为 1000 µF / 10 V 低阻抗电解电容。本体固定在机壳内，用短线连接到 D1 上方的 C1 焊线孔。左侧带「+」标记的 1 脚接舵机 5 V 母线，右侧「−」标记的 2 脚接地。电容和线束需要独立固定，避免拉扯 PCB 焊点。首板验证上电启动和多路舵机同时动作时的 5 V 压降。[参考电容规格](https://na.industrial.panasonic.com/products/capacitors/aluminum-electrolytic-capacitors/lineup/aluminum-electrolytic-capacitors-radial-lead-type/series/83367/model/83608)

## 十路舵机信号

按正面俯视图从左到右排列，名称和顺序沿用原版。

| 插座 | 功能 | GPIO | SuperMini 接点 |
| --- | --- | --- | --- |
| S0 | R1 | GPIO1 | 侧边 |
| S1 | R2 | GPIO2 | 侧边 |
| S2 | L1 | GPIO4 | 侧边 |
| S3 | L2 | GPIO5 | 侧边 |
| S4 | R4 | GPIO6 | 侧边 |
| S5 | R3 | GPIO14 | 背部 |
| S6 | L3 | GPIO15 | 背部 |
| S7 | L4 | GPIO16 | 背部 |
| S8 | PAN | GPIO17 | 背部 |
| S9 | TILT | GPIO18 | 背部 |

使用 [ESP-IDF 的 SuperMini 直连配置](../../../firmware/espidf/README.md#build-and-flash)烧录。固件通过 MCPWM 生成十路独立 50 Hz PWM，沿用现有机械限位和校准。首板验证实际舵机能稳定识别 3.3 V 信号，并检查复位时的信号、上电误动作、并发运动压降和接地噪声。[Espressif MCPWM 通道说明](https://docs.espressif.com/projects/esp-faq/en/latest/software-framework/peripherals/mcpwm.html)

## KiCad 初版

![KiCad 初版 PCB 正面定位](kicad-placement.png)

打开 [KiCad 工程](kicad/sesame-distro-v4.1-lite.kicad_pro)、[原理图](kicad/sesame-distro-v4.1-lite.kicad_sch)或 [PCB](kicad/sesame-distro-v4.1-lite.kicad_pcb)。原理图已包含 2S 电源输入、十路 PWM、屏幕、相机以及主控供电隔离二极管 D1。CN1 输入前采用带保护 2S 电池及线束保险，保险规格按实测负载定。

| 放置基准 | KiCad 正面俯视坐标 |
| --- | --- |
| U1 SuperMini | 中心 (149.600, 114.097) mm，USB‑C 朝右并与原 V4.1 插入轴同线。按参考模型，母座口沿距右侧板边约 1.4 mm。 |
| S0–S9 舵机排针 | 1 脚 (101.900, 126.835) 至 (124.760, 126.835) mm，间距 2.54 mm，沿用 V4.1 的三孔位置和针序。 |
| U2 MP1584EN | 中心 (111.600, 109.700) mm，右侧 VIN、左侧 5 V 输出。 |
| CN2 相机电源 | 1 脚 (146.050, 126.950) mm，电池座左侧。与电池座封装本体的平面间隙约 2.15 mm，插头与线束待试装。 |
| D1 防倒灌二极管 | 阴极 (135.900, 128.500) mm，位于下板边，避开舵机 PWM 扇出区域。 |
| 板框、安装孔 | 沿用原 V4.1 的 14 段 Edge.Cuts 和四个 M2 孔中心。 |

PCB 已建立天线禁铜区，范围待整机射频与结构验证后定案。PCB 采用四层作为布线起点。SuperMini 的 GPIO14–18 表贴焊盘位置由背面引脚图镜像换算；降压板焊孔来自参考商品图。两处封装均为定位稿，定板前需用同批实物复核并做 SuperMini 加热台焊接试片，同时试插尾部 USB、检查右侧螺丝头和电池插头净空。物理尺寸与插拔需以此 PCB 初版及实际部件为准，上面的彩色图用于说明功能分区。

PCB 已按现有布局布通。舵机 5 V 在 In2.Cu、GND 回流在 In1.Cu，主干均为 2.0 mm，In1.Cu 同时铺地。十路 PWM 主要走外层，在天线禁布区南侧通过。电池输入走 B.Cu，常规段 1.6 mm，经过天线禁布区北侧的窄段为 0.8 mm。

KiCad 10 ERC、DRC 和原理图一致性检查均通过，0 个未连接。MCPWM 固件及实物压降、温升和并发负载验证待完成。

工程依据见[原版 V4.1](../distro-v4.1/README.md)、[屏幕固件](../../../firmware/espidf/main/oled_display.hpp)、[舵机固件](../../../firmware/espidf/main/servo_controller.cpp)及[Espressif 射频布局指南](https://docs.espressif.com/projects/esp-hardware-design-guidelines/en/latest/esp32s3/pcb-layout-design.html)。
