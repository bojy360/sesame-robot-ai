# Sesame 摄像头模块（ESP32-CAM 从设备）

把摄像头从 ESP32-S3 主板上拆出来，换成一块 **ESP32-S3-CAM V1.1**（背面丝印 `ESP32CAM_V1.1 (303ESPCAM01)`，OV2640，带 TF 卡槽）、**emakefun ESP32S3-CAM** 或 **AI-Thinker ESP32-CAM**（OV2640）装到云台上，构建时按 `idf.py set-target` 选择芯片，S3 的两种板子再在 `menuconfig` 里选。下文的“ESP32-CAM”和“模块”泛指这两种板，有差别的地方会单独说明。云台上只需要走 **5V 和 GND 两根线**，原来的 15～18 根 DVP 并口线全部取消。

- **ESP32-S3（主设备）**：继续负责舵机、云台、OLED、蓝牙和配网；通过加密的 ESP-NOW 把 Wi-Fi 凭据下发给摄像头模块，并把模块的 IP 报告给 App。
- **ESP32-CAM（从设备，本固件）**：连接同一个路由器，自己提供 `/capture` 和 `:81/stream`，视频直接从模块发到手机，不经过 S3 转发。

原来的"OV2640 直接接 S3"方案保留不变，仍然是 S3 固件的默认选项；两种方案二选一。

> [!WARNING]
> 本方案已在 ESP-IDF 6.1 上编译通过，**尚未在实际硬件上验证**，ESP32S3-CAM 版本同样只验证过编译。首次使用时请按下文的"验证步骤"逐项检查。

## 硬件

| 组件 | 说明 |
| --- | --- |
| ESP32-S3-CAM V1.1（303ESPCAM01，OV2640，27×40 mm）、emakefun ESP32S3-CAM（ESP32-S3R8，8 MB Flash，8 MB PSRAM，配 OV2640 或 GC2145）或 AI-Thinker ESP32-CAM（OV2640，4 MB PSRAM） | 其他厂家的板子引脚可能不同。OV2640 自己输出 JPEG；GC2145 没有 JPEG 输出，固件开机时自动识别，改由芯片软件压缩，帧率会明显降低，分辨率优先用 QVGA |
| USB-C 数据线（ESP32S3-CAM），或 ESP32-CAM-MB 烧录底板 / USB-TTL（3.3V 电平，ESP32-CAM） | ESP32S3-CAM 用板载 Type-C 烧录和看日志；ESP32-CAM 没有 USB 口，烧录必须用底板或 USB-TTL |
| 5V 降压模块（如 MP1584，≥2A，可调） | 摄像头专用，从电池开关后取电 |
| 470 µF 电解电容（耐压 ≥10V）+ 0.1 µF 瓷片电容 | 焊在 ESP32-CAM 的 5V/GND 旁边 |
| 24～26 AWG 硅胶线 | 穿过云台的 5V、GND |

### 供电接线

```text
2S 电池 ─ 开关 ─┬─ 原 5V 降压（≥5A）──→ PCA9685 V+（舵机），V+ 端并 1000 µF
                └─ 新 5V 降压（≥2A）──→ ESP32-CAM 5V 引脚（云台上，仅 2 根线）
                                         └ 就近并 470 µF + 0.1 µF
所有 GND（电池负极、两个降压模块、PCA9685、ESP32-S3、ESP32-CAM）必须共地
```

> [!IMPORTANT]
> - **先调电压再接板子**：可调降压模块的出厂电压不一定是 5V。先只接电池，用万用表把输出调到 5.0～5.1V，再接 ESP32-CAM。
> - 接 ESP32-CAM 的 **`5V` 引脚**，不要接它的 `3.3V` 引脚：板载 LDO 需要 5V 输入，直接喂 3.3V 容易欠压重启。
> - **不要和舵机共用一个 5V 降压**：舵机启停时的电压跌落会让 ESP32-CAM 欠压复位（串口日志出现 `Brownout detector was triggered`）。
> - 电解电容有极性：有色带的一侧是负极，接 GND。
> - 接线前关掉开关并拔掉电池。ESP32-CAM 放在烧录底板上、或 ESP32S3-CAM 插着 Type-C 时，不要同时接外部 5V。
> - Wi-Fi 发射加摄像头的峰值电流约 500 mA 以上。ESP32-CAM 的白色闪光灯（GPIO 4）还要再加上百 mA，只在拍照时短暂点亮；emakefun ESP32S3-CAM 的两颗闪光灯在 GPIO 3，每颗只串 2 kΩ 限流，亮度和电流都小得多；ESP32-S3-CAM V1.1 的闪光灯在 GPIO 1，LED 没有限流电阻，见下文“ESP32-S3-CAM V1.1”。
> - ESP32S3-CAM 背面的 3.7V 电池焊点在本方案中不使用，不要把 2S 电池接到这里，也不要接到 `5V` 排针。

## ESP32-S3-CAM V1.1

艾尔赛（LC Technology）ESP32S3 摄像头，产品编码 705DESP32S3CAM01，原理图为 `ESP32CAM_V1.1(303ESPCAM01)`。以下引脚按原理图和厂家 CameraWebServer 例程核对过。

- 在 `menuconfig` → *Sesame camera module* → *ESP32-S3 camera board* 中选择 **ESP32-S3-CAM V1.1**（新配置的默认选项）。旧 `sdkconfig` 里没有这个选项，第一次构建也会自动选它；还在用 emakefun 板的话要手动改回来，*Flash LED GPIO* 和 *Flash LED lights when its GPIO is low* 也要一起改（3、关闭），因为 `sdkconfig` 里已经存下的数值不会随板子切换。
- 摄像头接法与 ESP32-S3-EYE 相同：XCLK 15、SDA 4、SCL 5、D0～D7 = 11、9、8、10、12、18、17、16、VSYNC 6、HREF 7、PCLK 13。CAM_RESET 经 10 kΩ 上拉，PWDN 接地，都不占 GPIO。摄像头的 2.8V 和 1.5V 由板载 ME6211 从 5V 降压得到。开机日志出现 `camera ready on ESP32-S3-CAM V1.1: PID 0x26 (OV2640)` 说明摄像头正常。
- **闪光灯在 GPIO 1，低电平点亮**：GPIO 1 经 1 kΩ 驱动 SS8550（PNP，发射极接 3V3），集电极直接接 LED，**没有串联限流电阻**。固件只在拍照时短暂点亮；调试网页的「常亮」30 秒后自动关闭，不要改成长时间常亮。
- 板子只有一颗红色电源灯（3V3 经 1 kΩ），没有可编程的状态灯（GPIO 2 引到了排针上），所以链路状态看 App 或 `/status`。
- 芯片是 ESP32-S3，内置 8 MB 八线 PSRAM（占用 GPIO 35～37），外置 W25Q128 16 MB Flash。固件按 8 MB 使用 Flash，分区够用。
- Type-C（丝印 `USB OTG`）的 DP/DN 直连芯片的 GPIO 19/20，没有 USB 转串口芯片，烧录和看日志都走 USB-Serial-JTAG。U0R/U0T 只引到了排针上。连不上时按住 `BOOT`（GPIO 0，排针 `IO0` 接 GND 也可以），再按 `RST`，然后松开。
- 排针上可用的引脚：IO14、IO21、IO41、IO42、IO45、IO46、IO2、IO0（启动引脚）。TF 卡槽本固件不使用。

## 配对密钥

S3 和摄像头模块共用一把 128 位配对密钥。它既用来加密 ESP-NOW 链路（Wi-Fi 密码通过这条链路下发），也用来认证每一条消息。**两边的密钥不一致时，链路不会建立。**

1. 生成一把新密钥（每台机器人一把，不要使用任何文档里的示例值）：

   ```bash
   openssl rand -hex 16
   ```

2. 在**两个**工程中分别执行 `idf.py menuconfig`，进入 *Sesame camera link (ESP32-CAM slave)* → *Pairing key*，填入同一个 32 位十六进制字符串。
3. 密钥保存在各自的 `sdkconfig` 中；`sdkconfig` 已被 `.gitignore` 忽略，**不要把它提交到仓库或发给别人**。换密钥后两块板都要重新烧录。

密钥为空或格式不对时，固件照常启动，但日志会提示 `CONFIG_SESAME_CAMLINK_KEY must be 32 hex characters`，并且不建立链路。

## S3 主设备设置

在 `firmware/espidf` 中：

```bash
idf.py menuconfig
```

- *Sesame robot* → *Camera* 选择 **ESP32-CAM camera module (power only, linked over ESP-NOW)**；
- *Sesame camera link (ESP32-CAM slave)* → *Pairing key* 填入配对密钥。

然后照常构建和烧录（见 [`../espidf/README.md`](../espidf/README.md)）。这个模式下 S3 不再初始化本地摄像头，原来的 DVP 引脚全部空出来；云台舵机仍然由 S3 的 PCA9685 控制（CH11/CH15），不受影响。

## 构建与烧录摄像头模块

需要 ESP-IDF 6.1 或更高版本。在本目录执行：

```bash
idf.py set-target esp32s3
```

```bash
idf.py menuconfig
```

```bash
idf.py build
```

```bash
idf.py -p PORT flash monitor
```

- **选择板子**：上面的 `set-target` 用 `esp32s3` 表示 ESP32S3-CAM，用 `esp32` 表示 AI-Thinker ESP32-CAM。引脚由 `CONFIG_IDF_TARGET_ESP32S3` 切换，Flash、PSRAM 和控制台配置来自 `sdkconfig.defaults.<target>`。`set-target` 会重新生成 `sdkconfig`，**先把里面的配对密钥（`CONFIG_SESAME_CAMLINK_KEY`）记下来**，之后到 `menuconfig` 重新填。
- ESP32S3-CAM 用 Type-C 连接电脑，通常可以直接烧录，日志也走这个口；如果提示 `Failed to connect`，按住 `BOOT`，再按一下 `RESET`，然后松开 `BOOT`。
- 使用 ESP32-CAM-MB 底板时，大多数情况下可以自动进入下载模式；如果提示 `Failed to connect`，按住底板上的 `IO0` 键，再按一下 `RST`，然后松开 `IO0`。
- 使用 USB-TTL 时：`U0R`↔TX、`U0T`↔RX、GND 共地，烧录前把 **`IO0` 接 GND** 再上电；烧完后断开 `IO0`，然后重新上电运行。
- 固件只有一个约 3.9 MB 的应用分区和一个 64 KB 的崩溃转储（core dump）分区（`partitions.csv`），**只能用线烧录**，不支持无线升级。从 1.0.10 之前的双 OTA 分区版本换过来时，分区表变了，要用上面的 `flash` 命令完整烧录一次（会同时写入 bootloader 和新分区表）；`nvs` 分区位置不变，保存的 Wi-Fi 网络不会丢。
- *Sesame camera module* 菜单可以设置板子、分辨率、帧率上限、JPEG 质量和画面翻转。**默认 640×480、不限帧率**：传感器出多少帧就发多少帧。640×480 走 OV2640 的 SVGA 模式，帧率由摄像头时钟决定：26.67 MHz 约 31 fps，20 MHz 正好 25 fps，16 MHz 约 20 fps。400×296 和 320×240 走 CIF 模式，传感器能出 50～65 fps，这时 Wi-Fi 的偶发卡顿会更明显。*Stream frame rate cap* 填非 0 时，视频流按这个帧率均匀发送；网络跟不上时不补发积压的帧，直接从当前帧重新计时。调试网页上可以临时修改。已有的 `sdkconfig` 保留原来选的分辨率和帧率。

  ESP32-S3-CAM V1.1 实测（信道 5，-25 dBm，画质 12，不限帧率，每组 12 秒）：

  | 分辨率 | 20 MHz | 26.67 MHz | 每帧 |
  | --- | --- | --- | --- |
  | 640×480 | 25.0 fps | 31.5 fps | 13～14 KB |
  | 400×296 | 31～42 fps | 49～55 fps | 7～8 KB |
  | 320×240 | 45～50 fps | 58～66 fps | 5 KB |
- **摄像头时钟（XCLK）按 Wi-Fi 信道自动选择**：传感器时钟和 8 位数据线会在整数倍频率上辐射谐波，板载天线就在几毫米外，谐波一旦落进 Wi-Fi 信道，模块自己的接收机就被干扰，收不到路由器的帧和 ACK，大包反复重传——信号明明很好（-50 dBm 左右），画面却只有个位数帧率。以下数据在 AI-Thinker ESP32-CAM 上测得，ESP32S3-CAM 的天线和布线不同，要重新测。实测信道 1：XCLK 20 MHz（谐波 2420 MHz）只有 3～4 fps、1400 字节 ping 平均 130 ms 并丢包；10 MHz 更差；关掉摄像头则完全正常；改用 80/3 = 26.67 MHz（谐波 2400.0 与 2426.7 MHz，都在 2401～2423 MHz 之外）后 30～45 fps、0 丢包。固件只用 80 MHz 能整除出来的时钟（26.67、20、16 MHz，24 MHz 这类除不尽的时钟会抖动，传感器出不了图），连上 Wi-Fi 后按信道选谐波离信道中心最远的一个，路由器换信道时自动切换（画面会断一下再自动重连）。AI-Thinker ESP32-CAM 选谐波离信道中心最远的时钟：信道 1、2、6、7、11、12、13 用 26.67 MHz，谐波离中心 8 MHz 以上；信道 3、4、5、8、9、10 最好也只有 6～8 MHz，帧率可能偏低。**ESP32-S3 板子优先用 26.67 MHz**（640×480 能到 31 fps），只有谐波离信道中心不到 4 MHz 的信道 4、9、10 才退回 20 MHz（信道 4、9）或 16 MHz（信道 10）；ESP32-S3-CAM V1.1 在信道 5（谐波离中心 5.4 MHz）上实测 26.67 MHz 没有受到干扰。**建议把路由器 2.4 GHz 固定在 1、6 或 11 信道**。`/status` 的 `channel` 和 `xclk`（kHz）显示当前选择。
- **连接信号最强的接入点**：Mesh 或多频路由器会让多个接入点用同一个名字，常常还在同一信道。ESP32 默认连第一个听到的，实测 6 次开机有 5 次连到了 -60 dBm 的远端节点，而旁边就有 -50 dBm 的节点，结果是几 fps、卡顿、断流。固件现在扫描全部信道并连信号最强的；信号掉到 -67 dBm 以下时，再找强 8 dB 以上的接入点自动切换过去。`/status` 的 `bssid` 是当前接入点，`diag.roams` 是切换次数，`rssi` 是实时值（模块倒装时把两个翻转选项都打开，相当于旋转 180°）。

## 固件版本

版本号在 [`CMakeLists.txt`](CMakeLists.txt) 的 `PROJECT_VER` 中（当前 `1.0.10`），开机日志打印 `firmware <版本号>`，`/status` 返回 `version`。

**无线升级（OTA）已停用**：模块不再提供 `POST /ota`，构建也不再额外生成带版本号的 `.bin`，改固件后直接 `idf.py -p PORT flash` 用线烧录。机器人固件和 App 的「固件升级」暂时保留，在 App 里点升级会在上传那一步失败（模块返回 404）。

## 工作流程

1. 照常用 App 通过蓝牙给**机器人**配网，摄像头模块不需要单独配网。
2. 摄像头模块上电后广播寻找机器人（还没有 Wi-Fi 时会在 1～13 信道之间轮询）；机器人用配对密钥验证后回应，双方建立加密链路。
3. **机器人连上 Wi-Fi 以后**，把同一组凭据加密下发给模块；模块保存凭据并连接路由器，之后重启也会自动重连。机器人只下发它自己成功连上过的网络。
4. 模块每 2 秒向机器人报告一次自己的 IP。App 通过蓝牙读取 `wifi.status` 时会多一个 `camIp` 字段（见 [`docs/ble-protocol.md`](../../docs/ble-protocol.md)），摄像头画面、VR 和"让浅脑用眼睛"都会自动改用这个地址；Quest 3 VR 驾驶舱（[`software/sesame-cockpit`](../../software/sesame-cockpit/README.md)）从 `/api/status` 读到同一个 `camIp`，大屏画面也会自动改连模块。
5. 在 App 里"忘记网络"时，机器人也会通知模块删除保存的网络。
6. **配网成功后，模块的 Wi-Fi 和视频不再依赖机器人**：和机器人失联（机器人关机、信号弱）时，模块留在自己的网络上照常出画面，ESP-NOW 只在当前信道上等机器人回来，不会断开 Wi-Fi 去找。只有模块自己的 Wi-Fi 连不上时（网络消失、密码改了）才在重连间隙轮询信道找机器人。
7. 给机器人**重新配网**（例如从家里 Wi-Fi 换到手机热点）后，两块板会处在不同信道上，模块收不到机器人。此时**重启一次模块**：开机 10 秒内在原网络上听不到机器人，模块就离开原网络、轮询信道找机器人（最多到开机后 40 秒），找到后机器人下发新网络；40 秒内没找到就回到原网络。正常开机时机器人在同一网络上，10 秒内就能听到，不会离开网络。

模块的状态灯**常亮**（emakefun ESP32S3-CAM 是 GPIO 2 的黄绿色 LED，ESP32-CAM 是背面的红色 LED，ESP32-S3-CAM V1.1 没有状态灯），表示已经和机器人建立链路并连上了 Wi-Fi。App 的「机器人信息」页有「ESP32-CAM 摄像头」一组，分别显示主从连接、模块 Wi-Fi、模块 IP，以及手机能否直接访问模块。

### 端点

| 地址 | 说明 |
| --- | --- |
| `http://<模块IP>/capture` | 拍一张 JPEG；加 `?flash=1` 时点亮闪光灯拍照 |
| `http://<模块IP>:81/stream` | MJPEG 视频流，同一时间只服务一个观看者 |
| `http://<模块IP>/status` | 模块的摄像头和 Wi-Fi 状态（JSON），含 `version`（固件版本）、`uptime`（开机秒数）、`reset`（上次重启原因：`brownout` 供电跌落，`int_wdt`/`task_wdt`/`watchdog` 看门狗），`stream`：视频流最近一个完整 5 秒在模块上测得的 `fps`、`kb`（每帧 KB）、`capture`（每帧等传感器的毫秒数）和 `send`（每帧发送的毫秒数），观看者离开后保留，`active` 表示现在是否有人在看；`crash`：上一次运行崩溃时保存到 flash 的转储摘要（崩溃的任务、`pc`、异常原因 `cause`、回溯地址 `bt`），没有崩溃时为 `null`；开机读出后就擦除，所以只反映最近一次。用崩溃那个版本的 ELF 解析地址：`xtensa-esp32-elf-addr2line -pfiaC -e build/sesame_cam.elf <pc> <bt…>`（ESP32S3-CAM 用 `xtensa-esp32s3-elf-addr2line`）；`diag`：开机以来的计数——`streams`（视频连接次数，持续增长说明画面在反复断开重连）、`robotLink`/`linkLosses`（与机器人的 ESP-NOW 链路及断开次数）、`wifiDrops`/`lastDropReason`（Wi-Fi 掉线次数和最近原因码）、`wifiSuspends`（为寻找机器人主动断开 Wi-Fi 的次数） |
| `http://<模块IP>/debug` | **调试网页**：实时画面（浏览器自己拆 MJPEG 帧，所以能按秒统计帧率和卡顿）、浏览器 fps / 模块 fps / 目标 fps / 每帧发送耗时 / 信号的 2 分钟曲线、板子和传感器型号、接入点和信道、事件记录（卡顿起止、重连、换接入点、漫游、Wi-Fi 掉线、模块重启及原因、上次崩溃）；分辨率、画质、帧率、摄像头时钟的临时设置；亮度、对比度、饱和度、曝光、白平衡、翻转的实时调节；闪光灯常亮和拍照。打开它会占用唯一的视频观看名额，App 的画面会暂停 |
| `GET http://<模块IP>/control` | 调试网页的设置接口，重启前有效：`frame=qvga\|cif\|vga`、`quality=4..63`（只有分辨率或画质变了才重启传感器）、`xclk=auto\|26666\|20000\|16000`（kHz）、`fps=0..60`（0 不限）、`brightness`/`contrast`/`saturation`/`ae=-2..2`、`wb=0..4`（自动、晴天、阴天、办公室、室内）、`vflip`/`hmirror=0\|1`、`flash=0\|1`（闪光灯常亮，30 秒后自动关）、`strobe=0\|1`（闪光灯爆闪，亮 50 ms / 灭 150 ms，默认关闭，30 秒后自动关）。只改画面和闪光灯，不涉及网络和固件。`/status` 相应多了 `board`、`sensor`、`fpsTarget`、`flashGpio`、`flash`、`strobe` 和 `tune` |
| `http://<机器人IP>/capture` | 机器人返回 307 重定向到模块，兼容旧客户端 |

## 验证步骤

1. **只接模块**（用 Type-C 或烧录底板供电），打开 `monitor`，应能看到 `camera ready: PID 0x26`（OV2640；GC2145 先有 `sensor without JPEG output` 和 `JPEG format is not supported` 两条提示，属于正常识别过程，随后是 `camera ready: PID 0x2145`）和 `looking for the robot (xx:xx:...)`。
2. **启动机器人**（已配好网），S3 的串口日志应依次出现：
   - `camera module xx:xx:... paired`
   - `sent Wi-Fi '<SSID>' to the camera module`
   - `camera module connected, IP 192.168.x.x`

   在 S3 串口输入 `camera`，会显示模块的在线状态和 IP。
3. 在浏览器打开 `http://<模块IP>/capture`，应该能看到照片。
4. 打开 App 的「机器人信息」，「ESP32-CAM 摄像头」一组应显示：主从连接「已建立」、模块 Wi-Fi「已连接」、App 访问「可以访问」。再打开摄像头画面，左下角显示的应是模块的 IP。
5. 最后改用独立的 5V 降压模块供电，让机器人走几步、转动云台，确认模块**不会重启**（日志中没有 `Brownout`），画面也不会断。

## 排查

| 现象 | 可能原因 |
| --- | --- |
| 两边都没有 `paired` 日志 | 配对密钥不一致或为空；两块板距离太远 |
| `paired` 后一直没有 `sent Wi-Fi` | 机器人自己还没连上 Wi-Fi（只下发已经成功连上的网络） |
| 模块 `connecting` 后变为 `failed` | 路由器只有 5 GHz（ESP32 只支持 2.4 GHz）或信号太弱 |
| 「主从连接」显示未建立，但画面正常 | 两块板连到了 Mesh 路由器的不同节点（不同信道），或机器人信号弱，ESP-NOW 收不到。不影响视频；但 App 要靠这条链路拿到模块地址和升级授权，让两者连接同一个 AP，或固定路由器的 2.4 GHz 信道 |
| 开机日志出现 `robot not heard at boot; leaving ...` | 开机 10 秒内没听到机器人：机器人没开机、换了网络或信号弱。模块会找到开机后 40 秒，找不到就回到原网络 |
| 画面卡顿、模块反复重启 | 供电不足：检查独立降压模块、电容和导线；查看日志中有没有 `Brownout` |
| 机器人一走路，画面先出条纹再卡住 | 模块和舵机共用 5V：舵机启动时电压被拉低，OV2640 数据出错（条纹），接着模块欠压重启。访问 `/status`，`uptime` 很小且 `reset` 为 `brownout` 即可确认。改用独立的 5V 降压模块并加电容（见上文"供电接线"）。App 会在画面中断 3 秒后自动重连，但只要共用电源，每次走路都会中断 |
| 帧率低（App 画面左下角的 fps 远低于 30） | App 正在播放时，用电脑浏览器打开 `http://<模块IP>/status` 看 `stream`。先看 `channel`：在 3、4、5、8、9、10 信道时，摄像头时钟的谐波离信道较近（见上文"摄像头时钟"），把路由器 2.4 GHz 固定到 1、6 或 11。① `fps` 也低、`capture` 大（超过 30 ms）：传感器出帧慢——分辨率是 VGA（上限约 25 fps，改成 CIF），或光线太暗、自动曝光拉长了曝光时间。② `fps` 低、`send` 大：Wi-Fi 慢——信号弱（看 `rssi`，低于 -70 dBm 就要靠近路由器或换位置），或路由器拥塞；`kb` 太大时调高 JPEG 质量数值（画质略降、每帧更小）。③ 模块 `fps` 正常但 App 显示的低：问题在手机端，例如手机连的是另一个 AP 或 5 GHz 与 2.4 GHz 之间转发慢 |
| 调试网页反复显示「视频流中断」，`/status` 的 `camera` 为 `false`，日志有 `Detected camera not supported` | 传感器在 SCCB 上没有应答。ESP32-S3-CAM V1.1 的传感器没有复位脚，ESP32 复位时它一直带电，偶尔会卡住总线。固件每次初始化前先疏通 SCCB 总线，失败后重试 3 次，之后每 5 秒再试一次（`cameraError` 是原因，`cameraRetries` 是重试次数）。一直恢复不了就**拔掉电源**再接上，让传感器真正断一次电；还不行就检查排线是否插到底、锁扣是否压下 |
| GC2145 帧率低，`/status` 的 `capture` 很大 | `capture` 包含软件压缩 JPEG 的时间。在 `/debug` 把分辨率改成 QVGA，或调大 JPEG 质量数值 |
| GC2145 画面颜色明显不对 | RGB565 字节序可能不符，把现象和 `/capture` 的照片反馈出来再调整 |
| 拍照或视频提示"摄像头不可用" | 摄像头排线没有插紧，或镜头模组损坏（日志：`camera unavailable`） |

## 安全说明

- Wi-Fi 凭据只在加密的 ESP-NOW 单播中传输（CCMP，密钥为配对密钥），每条消息还带 HMAC-SHA256 认证标签。凭据和"忘记网络"命令都必须回显模块当前的随机挑战值，模块接受一次后就更换挑战值，因此录下来的旧命令无法重放。
- 凭据只来自机器人，而机器人的凭据只能经由要求配对码认证的蓝牙配网服务获得，和 [`docs/ble-protocol.md`](../../docs/ble-protocol.md) 的约定一致。
- 与机器人一样，Wi-Fi 密码以明文保存在模块的 NVS 中；对外发布的设备应启用 flash 与 NVS 加密。
- 视频和拍照端点与机器人原来的一样，没有鉴权，局域网内任何设备都能访问。

## 代码结构

- `main/camera.cpp`：摄像头初始化（两种板的引脚）、GC2145 的软件 JPEG 压缩和闪光灯。
- `main/camera_wifi.cpp`：Wi-Fi 站点模式，凭据保存在 NVS，重连策略与机器人一致。
- `main/master_link.cpp`：ESP-NOW 从机，负责寻找机器人、上报状态、接收凭据。
- `main/http_server.cpp`：`/capture`、`/status`、`:81/stream`。
- 链路协议与 S3 主机共用 [`../components/sesame_camlink`](../components/sesame_camlink)，S3 端实现在 [`../espidf/main/camera_link.cpp`](../espidf/main/camera_link.cpp)。
