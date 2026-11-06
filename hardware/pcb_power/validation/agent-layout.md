# rev B 独立 PCB 布局审查

审查日期：2026-11-05。对象为当前 KiCad PCB 和 `production/Gerber_Sesame-Power-Board-revB.zip`，没有修改原设计。主线程另做 ERC/DRC/电气仿真。本报告的数值是几何测量，不是寄生参数或温度仿真。

## 需要处理的布局风险

### P1：U2/U3 和去耦电容缺少就近接地过孔

两层内层有 GND 铺铜，但电源区域接到这些内层的过孔分布很稀。KiCad 中已填充铜皮与过孔测量结果：

| 位置 | 到最近 GND 过孔的直线距离 |
| --- | ---: |
| U2.9，TPS56637 PGND | 2.632 mm |
| U2.3，TPS56637 AGND | 2.797 mm |
| C4 / C5 输入电容地端 | 6.365 / 6.605 mm |
| U3.4，AP63200 GND | 12.276 mm |
| C13 / C14 输入电容地端 | 6.304 / 8.424 mm |
| C16 / C17 输出电容地端 | 14.007 / 13.075 mm |

计入能连通各铜层的接地镀铜通孔，U3 最近的仍为 11.497 mm 外的 J5（CAM-）。C16/C17 最近接地通孔也是 J5，距离 5.254/6.047 mm。以上是中心到中心直线距离，实际绕行路径只会更长；顶层 GND 本身存在，不能据此称为“地未连接”。

TPS56637 PGND 周围 7 mm 内只有一个 GND 过孔，位于板内坐标 (8.508938, 4.5505)。U2 输出电容 C8/C9/C10 中心离芯片中心分别约 16.71/14.12/15.56 mm。该布置在回流阻抗、输入换流回路和散热方面明显偏离参考布局。原厂要求靠近引脚布置地过孔和去耦，并缩短和加宽开关节点；AP63200 也要求输入/输出电容地端有足够过孔。参见 [TI TPS56637 手册 §10，PDF 24–25 页](https://www.ti.com/lit/ds/symlink/tps56637.pdf) 和 [Diodes AP63200 手册 Layout，PDF 15 页](https://www.diodes.com/assets/Datasheets/AP63200-AP63201-AP63203-AP63205.pdf)。

建议在下单前重排 U2/U3 及其电感、输入/输出电容，给芯片功率地和电容地端各补就近过孔，使高频回流直接接入内层。U2 模拟反馈地应按原厂要求单点接功率地。理想元件 SPICE 不含这些寄生参数，不能用仿真通过消除该风险。是否发生纹波、振铃、误触发、过热，需要样板负载与示波器测量；本审查没有实测证据断言必然失效。

生成代码原因：`scripts/route.py:93–124` 的 `tie_islands()` 每个外层铜岛只寻找一个能放下过孔的位置，优先保证岛连通；它没有针对电源芯片和去耦的局部回流/热过孔约束。PCB 实际过孔可见 `kicad/sesame-power-board.kicad_pcb:17820` 和 `:17852`；器件摆放见 `scripts/design.py:104–106`、`:134–144`。

### P2：SW5 芯片出口有未被铺铜覆盖的窄颈

`kicad/sesame-power-board.kicad_pcb:20774` 附近有从 (11.7817, 7.8498) 到 (11.1348, 7.8498) 的 SW5 走线，长 0.6469 mm，宽 0.15 mm。SW5 铺铜从 y=8.5 mm 起，故芯片出口这段没有获得铺铜加宽。U2 SW 焊盘中心到 L1 输入焊盘中心直线约 6.22 mm。

该短颈会增加功率开关电流路径阻抗，应和上述布局一起改成短而宽的连接。不能把整条 SW5 都说成 0.15 mm：后面大部分主干已有铺铜。也不能单凭这段很短的窄颈断言一定烧线。

### P2：L1 “10A”标注混淆饱和电流与温升电流

实际采购 ASPI-0630LR-3R3M-T15 在原厂 Revision C 中是 9.5 A 典型饱和电流、6.5 A 典型温升电流（温升 40°C 条件），DCR 最大 28 mΩ。`scripts/design.py:100` 及 BOM 的“3.3uH 10A”不等于可连续带 10 A。板上 3 A 电池预算下，这不是独立的超额证据，但文案应明确两类额定值。参见 [Abracon ASPI-0630LR 原厂手册，第 1 页](https://abracon.com/Magnetics/power/ASPI-0630LR.pdf)。

## 未发现的问题与已通过的交叉检查

- TPS56637 的自定义不规则封装、AP63200 TSOT26 的引脚方向与原厂 pin assignment 相符，未发现引脚编号交换。该结论不涵盖未经实物确认的 SuperMini 排距和引脚顺序。
- PCB 为 4 层，In1/In2 为 GND 铜层，陶瓷天线区有全铜层禁布区。
- 用 KiCad 10.0.6 从当前 PCB 重新导出 10 个 Gerber 和 2 个钻孔文件，与发布 ZIP 去除生成时间行后，12/12 文件其余内容完全一致。job 文件也只差生成时间。因此没有发现当前生产包落后于 PCB 的情况。证据见 [gerber-comparison.json](layout/gerber-comparison.json)。

![按实际已填充铜皮重绘的正面铜层，坐标相对板子左上角，单位 mm](layout/copper-top.png)

复跑只读测量与生产包对比：

```sh
/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/Current/bin/python3 hardware/pcb_power/validation/check_layout.py
```

详细测量见 [layout_metrics.json](layout/layout_metrics.json)。图中焊盘用矩形示意，尺寸和网络来自 PCB，最终制造几何以 KiCad/Gerber 为准。
