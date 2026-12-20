# Sesame Robot AI

> 基于开源项目改装开发：https://github.com/dorianborian/sesame-robot 
> 
![IMG_20261220_122839](assets/IMG_20261220_122839.jpg)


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

| 模块 | 目录 | 说明 | 文档 |
| --- | --- | --- | --- |
| App 控制器 | [`app/flutter_sesame`](app/flutter_sesame) | Flutter 移动端控制器，支持 BLE 控制与配网 | [README](app/flutter_sesame/README.md) |
| 主控固件 | [`firmware/espidf`](firmware/espidf) | ESP32-S3 SuperMini 固件（ESP-IDF） | [README](firmware/espidf/README.md) |
| 摄像头固件 | [`firmware/espidf-cam`](firmware/espidf-cam) | ESP32S3-CAM 摄像头从设备固件（ESP-IDF） | [README](firmware/espidf-cam/README.md) |
| PCB 设计 | [`hardware/pcb/distro-v4.1-lite`](hardware/pcb/distro-v4.1-lite) | 电源与接口分配板（Distro V4.1 Lite） | [README](hardware/pcb/distro-v4.1-lite/README.md) |
| VR 驾驶舱 | [`software/sesame-cockpit`](software/sesame-cockpit) | Meta Quest 3 VR 驾驶舱（Godot 4） | [README](software/sesame-cockpit/README.md) |

### App 控制器

目录：[`app/flutter_sesame`](app/flutter_sesame) · 详细说明见 [app/flutter_sesame/README.md](app/flutter_sesame/README.md)

![App 控制器](assets/716dfc7820e69afa2972ec03072eb779.jpg)

### 固件烧录

- **ESP32-S3 SuperMini（主控）**：[`firmware/espidf`](firmware/espidf) · [烧录与使用文档](firmware/espidf/README.md)
- **ESP32S3-CAM（摄像头）**：[`firmware/espidf-cam`](firmware/espidf-cam) · [烧录与使用文档](firmware/espidf-cam/README.md)

### PCB 设计

目录：[`hardware/pcb/distro-v4.1-lite`](hardware/pcb/distro-v4.1-lite) · 详细说明见 [hardware/pcb/distro-v4.1-lite/README.md](hardware/pcb/distro-v4.1-lite/README.md)

| PCB 预览 1 | PCB 预览 2 |
| --- | --- |
| ![PCB 预览 1](assets/17976534757978.jpg) | ![PCB 预览 2](assets/17976535088706.jpg) |

### Quest 3 VR 驾驶舱

目录：[`software/sesame-cockpit`](software/sesame-cockpit) · 详细说明见 [software/sesame-cockpit/README.md](software/sesame-cockpit/README.md)

![Quest 3 VR 驾驶舱](assets/ScreenShot_2026-12-19_121014_002@2x.png)

