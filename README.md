# Sesame Robot AI

> 基于开源项目改装开发：https://github.com/dorianborian/sesame-robot 


## 材料清单
| 组件 | 数量 | 说明 |
| --- | ---: | --- |
| ESP32-S3 SuperMini | 1 | 主控制器|
| ESP32S3-CAM | 1 |摄像头控制器 |
| OV2640  | 1 | 摄像头模块 |
| MG90S舵机 | 10 | 8 个腿部舵机 和 2 个云台舵机 |
| 拓竹7.4V 800mAh锂电池 | 1 | ![e2010a42455c7bc24ae6783e9df1c154](assets/e2010a42455c7bc24ae6783e9df1c154.jpg)|
| 降压版5v5a | 1 |  |
| M2自攻螺丝 | N |  |

## 工程说明
APP控制器
sesame-robot-ai/app/flutter_sesame
![716dfc7820e69afa2972ec03072eb779](assets/716dfc7820e69afa2972ec03072eb779.jpg)


ESP32-S3 SuperMini 烧录
sesame-robot-ai/firmware/espidf

ESP32S3-CAM 烧录
sesame-robot-ai/firmware/espidf-cam

PCB设计
sesame-robot-ai/hardware/pcb/distro-v4.1-lite
![](assets/17976534757978.jpg)
![](assets/17976535088706.jpg)


Quest 3 VR 驾驶舱
sesame-robot-ai/software/sesame-cockpit
![ScreenShot_2026-12-19_121014_002@2x](assets/ScreenShot_2026-12-19_121014_002@2x.png)

