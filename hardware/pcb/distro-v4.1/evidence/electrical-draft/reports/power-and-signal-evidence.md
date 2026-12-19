# 电源动态与信号验证依据（2026-11-15落实版）

本文区分执行结果、典型参数计算和缺少保证的边界。所有判据继续保留；未使用QC确认豁免。

## SPI：已落实10MHz默认配置并编译

现有ST7789S V1.3第42页Table6要求写周期至少66ns，高/低至少15ns，建立/保持至少10ns。Kconfig和n16r8/supermini预设均改为10MHz，mode3/50%占空比。模型周期100ns、高低各50ns，对应周期裕量34ns、脉宽各35ns；建立时间剩余发送延迟/偏斜/边沿预算40ns。

ESP-IDF6.1、n16r8+ST7789独立构建成功，见firmware-build-61.log，产物在firmware/espidf/build-electrical-10mhz-n16r8/。没有连接可刷写ESP32设备，未刷入实物。缺精确屏幕模块/芯片确认、最大/最小发送延迟和实际边沿/偏斜，仍不能把时钟预算通过写成完整SPI通过。没有挪用其他ST7789变种的更快判据。

## PWM：十路真实端点和两种计数路径

S0–S7对应PCA9685 CH0/2/4/6/8/10/12/14；S8为CH11云台水平，S9为CH15俯仰。驱动脚和连接见[pwm-firmware-basis.json](pwm-firmware-basis.json)，[可复算脚本](recalculate-pwm-firmware-basis.py)。腿部对脉宽和计数两次向下截断；云台使用lround。25MHz典型时钟、prescale121的周期为19.98848ms。前九路完整0–180度包络典型脉宽497.76–2498.56us，S9现配70–115度为1278.56–1776.32us。App的十路检查采用覆盖实际钳位的完整包络，不将S9包络冒充实际角度范围。

[官方PCA9685数据手册](https://www.nxp.com/docs/en/data-sheet/PCA9685.pdf)的典型振荡频率不能替代实际时钟保证。[TowerPro MG90S原厂页面](https://towerpro.com.tw/product/mg90s-3/)仍未提供本项目所需的接收电压/脉宽保证。需取得实际舵机规格和时钟校准；不能用“常用50Hz”自动放行，500us命令也不能据此承诺实际脉宽不低于500us。模型未证明线缆/接地噪声、机械端限或全数字行为。

## USB：补齐板级分段证据，保留阻抗和实测缺口

只读提取实际KiCad铜中心线最短路径，U1.14到USBC1.A6为39.4562mm，U1.13到USBC1.A7为46.3565mm，各2次换层，板级差6.9003mm。该路径长度不含孔壁高度、模组内部、连接器及线缆。沿路径按相邻内层GND投影作筛查，分别约2.144/1.201mm没有相应GND覆盖；换层回流与实际参考须结合叠层复核。

明细见[usb-board-paths.json](usb-board-paths.json)、[只读复算脚本](calculate-usb-board-paths.py)。[Espressif官方指南](https://docs.espressif.com/projects/esp-hardware-design-guidelines/en/latest/esp32s3/pcb-layout-design.html)所要求的阻抗、参考和布线约束仍需验证。缺工厂介电叠层、完整通道/ESD寄生、阻抗求解、眼图和枚举，未给USB通过结论。本轮USB铜路未改动。

## 逻辑电源与相机电源

SY8120B1：仍未获得精确可执行动态模型；[Silergy官方在线仿真](https://www.silergy.com/onlinesimulation)的TryNow实际重定向登录。模型资料不能由其他控制器替代。局部铜路修改后，lower_tolerance工况3V3工作点3.1107858V，扣实际正/地压降后距离3.0V约75.22mV。0.55042A阶跃若控制暂不补能50us，理想储能约365.9uF，标称200uF只对应约27.33us的理想无响应时间。这是敏感度假设，既不证明真实控制器失败，也不证明通过；还缺电容偏压/温度/公差有效容量和控制动态。

AP63205：官方公开资料已复核，仍未取得精确可执行闭环模型，SPICE目录的进一步访问遇到站点校验；不能据此断言厂家不存在模型。PFM、软启动与补偿仍未验证。LM66100原模型的ZX兼容问题已落实独立6ms测试，见[lm66100-zx-compatibility.md](verification-sources/lm66100-zx-compatibility.md)与[完整波形图](lm66100-functional-waveforms.png)。该兼容回归不证明AP63205动态，也不覆盖泄漏、温度、实际反向峰值额定或完整相机供电。

相机下游C41标称10uF，仅在LM已关断且上游不能补能时，按现有0.42A保持预算对应约8.67us理想时间；上游141uF不作为该隔离保持储能。此计算不是AP63205正常负载阶跃模型。所有公式和假设见[power-boundary-calculations.json](power-boundary-calculations.json)。

## 当前仍阻断放行的证据

- BAT_IN、VSYS的原70%载流预警未全部消除；CN1输入额定接近与U3热条件没有被铜线加宽替代。
- SY8120B1/AP63205精确动态模型或等效的实测边界、电容有效容量及实际负载未补齐。
- SPI收发延迟/实物屏幕、PWM接收规格/时钟、USB实际叠层/通道/眼图/枚举未补齐。
- 原有缺失额定值和实物贴装/制造覆盖边界继续保留，未猜测参数或确认黄色项。

以上缺口存在时，electricalFunctionVerified必须保持false。最终执行状态由同目录electrical-implementation-result.md及qc.json记录。
