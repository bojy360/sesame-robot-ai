# LM66100 ZX兼容移植依据与边界

原件是TI SLVMD40B包内LM66100_TRANS.lib，版本1.10；原版权和模型说明均保留。原模型两处ZX调用的第三脚分别通过R_R1、R_R41接1Ω到地。[Cadence官方ZX说明](https://resources.pcb.cadence.com/pspice-application-notes/pspice-modeling-voltage-controlled-resistors-and-capacitors-in-pspice)给出输出阻抗为控制电压乘参考阻抗，输出端为第4/5脚。

两处调用仅转写为B电流源：LOAD端 I=V(第4脚,第5脚)/max(V(DROP),1n)，LOAD1端同理采用TON。其余TI二极管、开关、比较器及延时保持。1nΩ只是零控制电压的防奇异地板；对照1µΩ，3/10µF各一组，全部运行到6ms，稳态4.9508166V一致。原始cir、敏感度结果均在本目录，App重新执行的波形和日志在板旁.verification/。

这只是工程兼容移植，未获TI对ngspice认证。3µF不是C41有效容量的保证；10µF只是标称。理想5V输入和20mΩ串阻不代表AP63205真实输出阻抗。输入跌落期间有短时反向脉冲，本轮不把该峰值当作已验证额定。

TI原模型明确不覆盖静态/泄漏电流与温度。本轮因此不拿仿真微小漏电作为泄漏保证，只检查内部EN_DRV导通/关断逻辑与沿用的输出电压窗口。完整相机支路仍由camera_dynamic_missing阻断。

来源：[TI原始模型包](https://www.ti.com/lit/zip/slvmd40)；Cadence官方ZX说明本地副本为cadence-zx.pdf，下载地址和哈希保留在manifest.json。不得把兼容移植单项通过写成AP63205、相机、全PVT或实物通过。
