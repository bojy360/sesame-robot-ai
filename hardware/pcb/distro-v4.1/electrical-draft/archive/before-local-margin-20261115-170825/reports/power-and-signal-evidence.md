# 两路电源与信号验证依据复核

## SY8120B1逻辑电源

采用原厂AN_SY8120B1应用手册：500kHz是重载典型频率，Instant-PWM并不提供可直接填入仿真的全条件恢复时间。输出电容推荐大于22µF，电感按负载与纹波选取；当前U4为4.7µH±20%，C14/C42共200µF标称。MLCC在3.2V直流偏压、温度及公差下的有效容量仍缺保证值。

低公差直流扣除已有正负铜路电位差后，到ESP32推荐3.0V下限仅约70.9mV。0.08→0.63042A阶跃在假设50µs无控制响应期间，即使ESR为零也需至少388.3µF有效储能；200µF标称值理想储能仅支持约25.8µs，80µF有效容量约10.3µs。**50µs是敏感度假设，并非已证实控制器延迟；此结果不证明实物必然掉电，也不能证明200µF足够。** 保留动态未验证。

## AP63205与LM66100相机电源

[Diodes产品页](https://www.diodes.com/part/view/AP63205)及原厂手册明确1.1MHz典型、PFM、内部补偿和约4ms软启动。公开技术文档列表未找到本型号完整SPICE模型；不以同系列固定PWM版本替代。

已下载[TI LM66100官方SLVMD40B模型](https://www.ti.com/lit/zip/slvmd40)，模型库中的两处X_X_LOAD调用`ZX`，但整个下载包未定义该子电路；独立最小网表执行得到unknown subckt。原始包、库、最小网表和失败日志见[来源目录](verification-sources/)。没有猜测ZX内部行为来制造通过。 后续已从[Cadence原厂应用说明](https://resources.pcb.cadence.com/pspice-application-notes/pspice-modeling-voltage-controlled-resistors-and-capacitors-in-pspice)确认ZX是ANL_MISC.LIB通用受控阻抗，端口顺序与输出阻抗=控制电压×参考阻抗均有依据。按此关系补入数学等价依赖后可执行到约4.997ms，但6ms完整启动/输入掉电窗口未完成；没有用部分波形放行。Cadence资料、等价依赖网表和本轮失败状态也已保存于来源目录。

C37-C39共141µF标称位于LM66100上游，不能算作反向阻断后相机侧储能；相机侧C41仅10µF标称。相机工程下限4.5V不是相机厂家完整保证条件。按当前静态剩余约364mV、0.08→0.5A阶跃，10µF理想下游储能只能支持约8.67µs无响应；有效容量更小则更短。相机真实负载、MLCC有效容量、控制恢复与线缆还需补充模型或测量。

两路电源的电感纹波与储能条件计算、敏感度表及边界见[数值明细](power-boundary-calculations.json)与[复算脚本](recalculate-power-boundaries.py)。频率±20%与ESR20mΩ均为敏感度，不是厂家保证值。CCM纹波公式不能代替PFM、启动、反向阻断或闭环稳定性验证。

## SPI

当前固件`oled_display.cpp`使用mode3、50%占空比；`sdkconfig.n16r8`配置40MHz。工程内ST7789S V1.3手册第42页Table6经页面核对：写周期最小66ns，高/低脉宽最小15ns，数据建立/保持最小10ns，输入边沿不大于15ns。

40MHz周期25ns、半周期12.5ns，均不满足该手册要求。这是已明确的规格筛查失败，不能继续以“能亮屏”或典型工作现象放行。建议候选10MHz：周期100ns、半周期50ns，对10ns建立要求留下40ns发送延迟/线缆偏斜/边沿预算；仍须确认实物模块精确芯片与底板，并验证这些剩余条件。**本轮未擅自修改固件或把降频候选记作已实施。**

[手册第42页截图](verification-sources/st7789s-p42.png)已留存。按实际封装脚号核对：本板SCL为U1.19→JST1.3（网络IO11），MOSI为U1.20→JST1.4（网络IO12）。

## PWM

NXP PCA9685的25MHz仅典型值；固件prescale121、4096计数得标称50.0288Hz，每计数4.88µs。按固件20ms换算并向下取整，500–2500µs命令得到名义497.76–2498.56µs。

[原厂MG90S页](https://towerpro.com.tw/product/mg90s-3/)提供1µs死区、25cm线长与电源/机械规格，没有给输入VIH/VIL、保证脉宽范围或堵转电流。1µs死区不能当作PWM接收电压门限。PCA9685在VDD3.0V、输出10mA条件仅保证VOH≥2.3V，不能据此假设实际舵机一定接受。需要实际舵机来源与接收规格，或对样品测量频率、输入阈值、脉宽、地弹和负载。

## USB

[Espressif官方指南](https://docs.espressif.com/projects/esp-hardware-design-guidelines/en/latest/esp32s3/pcb-layout-design.html)要求差分对90Ω±10%、等长并行、连续参考层，换层时补回流地孔。[原理图指南](https://docs.espressif.com/projects/esp-hardware-design-guidelines/en/latest/esp32s3/schematic-checklist.html)建议预留22/33Ω串联电阻及对地电容位置。

当前板D+与D-铜线总长约47.45/52.93mm，均跨F.Cu/In2.Cu/B.Cu且含ESD/连接器分支。5.48mm是总铜长差，不是已求得的端到端电长度差，更不能当USB眼图结论。当前没有专用串阻；是否补偿需要结合真实收发器与通道判断，不能自动增加。须取得工厂介电叠层/阻抗，检查每次换层参考与回流，再用收发器/ESD/连接器/线缆模型或样板验证眼图及枚举。USB仅接入而主板无电池时3V3不启动，不能声明此模式可枚举。

App已保存实际端点/铜几何和未验证原因。SPI/PWM/USB依据绑定固件内容哈希，修改固件后应重新检查，不能沿用旧结果。
