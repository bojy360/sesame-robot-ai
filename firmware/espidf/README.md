# Sesame ESP-IDF Firmware

This is the replacement firmware path for the Arduino sketch. It targets the ESP32-S3 and keeps robot control, networking, and future XiaoZhi AI work in one ESP-IDF/C++ project.

## Current milestone

The project initializes I2C on GPIO 8 (SDA) and GPIO 9 (SCL), configures a PCA9685 at address `0x40` for 50 Hz PWM, and provides the complete eight-servo motion layer. It includes the fixed V3.1 behavior mapping (`R1`, `R2`, `L1`, `L2`, `R4`, `R3`, `L3`, `L4` on the even channels 0, 2, ... 14), per-joint trim/direction/soft limits, staggered output, an interruptible FreeRTOS motion task, safe disabled startup, four-direction locomotion, and all legacy pose sequences. The robot is controlled over BLE by the Sesame App; Wi-Fi is station-only and provisioned from the App over an encrypted BLE service, after which the original H5 controller is served at the robot's LAN address and submits commands through the same motion queue as the serial console. A separate FreeRTOS task drives the legacy 128x64 face assets on a four-wire SPI SSD1306 and synchronizes faces with motion commands.

## Board and display selection

The board and the face display are chosen at the top of [`CMakeLists.txt`](CMakeLists.txt), or per build on the command line:

| Switch | Value | Hardware |
|---|---|---|
| `SESAME_BOARD` | `n16r8` | ESP32-S3 N16R8 carrier: 16 MB flash, 8 MB octal PSRAM, console on the USB-UART port |
| | `supermini` (default) | ESP32-S3 SuperMini (ESP32-S3FH4R2): 4 MB flash, 2 MB quad PSRAM, console on the native USB port |
| `SESAME_DISPLAY` | `ssd1306` | 0.96-inch 128x64 SSD1306 OLED, seven-pin 4SPI |
| | `st7789` (default) | 1.3-inch 240x240 ST7789 IPS TFT, seven-pin SPI without CS |

```sh
idf.py -DSESAME_BOARD=n16r8 -DSESAME_DISPLAY=ssd1306 build
```

Each board keeps its own configuration file, `sdkconfig.<board>`, seeded from `sdkconfig.defaults` plus `sdkconfig.defaults.<board>` (flash size, PSRAM mode, partition table and console), so switching boards never inherits stale flash or PSRAM settings. `menuconfig` edits the file of the selected board. Run `idf.py fullclean` after switching the board. Do not run `idf.py set-target` (or the IDE's *Set Target* action) again: it renames `sdkconfig.<board>` to `.old` and recreates it from the defaults, dropping menuconfig settings such as the camera pairing key. If that happened, rename the `.old` file back and run `idf.py reconfigure build`. The SuperMini uses `partitions_4mb.csv` (a single 3 MB application slot; the firmware has no OTA yet). The firmware logs `board <name>` at boot.

The SuperMini only supports the ESP32-CAM camera module (*Camera* → *ESP32-CAM camera module*): its edge pins cannot carry the 15-wire DVP bus, and its display uses GPIO 7 and 10. Selecting the local OV2640 with this board stops the build with an error.

## Wiring: PCA9685, OLED and camera

Power the system off before changing any wiring. The PCA9685, OLED and camera use separate buses but must share ground with the ESP32-S3 and external servo supply.

### PCA9685 I2C servo controller

| PCA9685 pin | Connect to | Purpose |
|---|---|---|
| `VCC` | ESP32-S3 `3.3V` | PCA9685 logic power |
| `GND` | ESP32-S3 `GND` | Logic ground |
| `SDA` | GPIO 8 | I2C data |
| `SCL` | GPIO 9 | I2C clock |
| `V+` | External regulated `5V +` | Servo power only |
| Power-terminal `GND` | External supply negative and ESP32-S3 `GND` | Common ground |
| `OE` | Leave disconnected | Outputs enabled by the module default |

Servos use every other PCA9685 header so the connectors are not packed side by side: CH0, CH2, CH4, CH6, CH8, CH10, CH12 and CH14 map to `R1`, `R2`, `L1`, `L2`, `R4`, `R3`, `L3`, and `L4`, respectively; the odd channels stay empty. The mapping is `kPcaChannels` in `main/servo_controller.cpp`. A two-servo camera gimbal uses two of the free odd channels: CH11 turns the base (pan) and CH15 tilts the camera. Its channels, angle limits (tilt defaults to 70-115 degrees, 20 down and 25 up from level, so the gimbal does not jam) and directions are in `idf.py menuconfig` → *Sesame robot* → *Camera gimbal*. The gimbal is independent of the legs: motions, `stop` and `off` leave it where it is, and its outputs are off until the first gimbal command. `main/gimbal_controller.cpp` moves it at 50 Hz with limited acceleration and sub-degree PWM steps, so App commands only set a target or a speed; a speed command expires 500 ms after the last refresh, and a BLE disconnect stops it. The gimbal servos draw from the same 5V `V+` rail as the legs; include them in the supply current budget. Start with one unloaded servo on CH0. Do not power servos from the ESP32-S3 3.3V pin or its USB supply. Use a regulated 5V servo supply rated for the expected current; all grounds must be common.

### Seven-pin SPI display

Both supported displays are seven-pin SPI modules whose pins come in the same order, so either one plugs into the same wires: the OLED's `CS` and the TFT's `BLK` (backlight) share a position and a GPIO. Do not use these tables for an I2C-configured four-pin OLED.

| OLED pin (`ssd1306`) | TFT pin (`st7789`) | `n16r8` | `supermini` | Function |
|---|---|---:|---:|---|
| `GND` | `GND` | `GND` | `GND` | Common ground |
| `VCC` | `VCC` | `3.3V` | `3V3` | Display power; do not connect to the servo `V+` rail |
| `D0` | `SCL` | GPIO 11 | GPIO 11 | SPI clock |
| `D1` | `SDA` | GPIO 12 | GPIO 12 | SPI data (MOSI) |
| `RES` | `RES` | GPIO 15 | GPIO 10 | Display reset |
| `DC` | `DC` | GPIO 14 | GPIO 13 | Data/command select |
| `CS` | `BLK` | GPIO 13 | GPIO 7 | OLED chip select / TFT backlight (on after the screen is cleared) |

On the SuperMini every display and PCA9685 pin is on the two edge rows; GPIO 14-18 and 21 are only pads on the back. The pins are collected in `main/oled_display.hpp`. Power down the robot before changing display wiring. The PCA9685 remains on GPIO 8/9 on both boards and is electrically independent from this SPI bus.

The 128x64 faces are drawn unchanged on the OLED. On the 240x240 TFT they are scaled to 240x120 with 2x2 supersampling (smooth edges) and centred vertically. The TFT also has a second, colour face set, the default: `main/color_face.cpp` draws each face as two glowing eyes with lids, shapes (hearts, stars, crosses, closed arcs) and small decorations (blush, tears, Zzz, sparkles, a talking mouth), and animates them at up to 25 fps with blinks, glances, a heartbeat or bouncing; switching faces blends the eyes and colours. Only the changed rectangle is sent, with two DMA band buffers so one band renders while the previous one is sent. Faces without a colour version (the rock-paper-scissors hands) still show their bitmap. The App's robot info page, the BLE `face.style` operation and the serial `facestyle` command switch between the two sets; the choice is saved in NVS. The log prints `color face: <fps> fps, <ms> ms/frame` every 10 s while colour faces run. The face task runs at priority 3 on the second core, below motion, gimbal and networking. The TFT runs in SPI mode 3, because modules without a CS pin need it. Its options are in `idf.py menuconfig` → *Sesame robot* → *Display (ST7789 TFT)*: face colour (RGB888, default white), 180-degree rotation, colour inversion (on for IPS panels; turn it off if the background shows white) and SPI clock (default 10 MHz, following the current ST7789S timing evidence; verify the exact panel and wiring before selecting a faster clock). The boot log shows `ST7789 SPI ready: CLK=11 DATA=12 RES=10 DC=13 CS/BLK=7` (SuperMini), or `SSD1306 SPI ready: ...` for the OLED.

While the App's robot draws a 16x16 pixel picture, and until its bubble is closed in the App, the BLE `canvas.clear` / `canvas` / `canvas.close` operations mirror it on the display (`canvas` capability, see [docs/ble-protocol.md](../../docs/ble-protocol.md)). The TFT fills the screen with 15x15-pixel cells in their colours; the OLED shows a centred 64x64 monochrome version, with every cell not in the background colour lit. The picture stays up until `canvas.close` (back to idle) or, with `canvas.show`, for `ms` (default 10 s); any face request replaces it, and the next `canvas` paint redraws the whole picture.

### OV2640 parallel camera

The firmware targets the 18-pin **BYDZ OV2640** breakout. It carries its own oscillator and has no `XCLK` pin, so the driver runs with `pin_xclk = -1`. SCCB uses I2C1 on its own pins; the PCA9685 keeps I2C0.

| Camera pin | ESP32-S3 pin | Function |
|---|---:|---|
| `3V3` / `GND` | `3.3V` / `GND` | Power; never the servo `V+` rail |
| `SDA` / `SCL` | GPIO 4 / GPIO 5 | SCCB (sensor registers) |
| `VS` / `HREF` / `PCLK` | GPIO 6 / 7 / 16 | VSYNC, line sync, pixel clock |
| `D0`-`D3` | GPIO 10, 17, 18, 21 | Data bits 0-3 |
| `D4`-`D7` | GPIO 39, 40, 41, 42 | Data bits 4-7 |
| `RST` | GPIO 1 | Reset, active low (optional, see below) |
| `PWDN` | GPIO 2 | Power-down, active high (optional, see below) |
| `FLASH` | GPIO 47 | Fill-light LEDs, active high (optional) |

The data and sync pins are in `main/camera_controller.hpp`; all 15 wires from `3V3` to `D7` are required, since the driver only supports the 8-bit DVP bus. `RST`, `PWDN` and `FLASH` are optional: tie `RST` to 3.3V (the driver then resets the sensor over SCCB), tie `PWDN` to GND, leave `FLASH` unconnected, and set the matching GPIO to `-1` in `idf.py menuconfig` → *Sesame robot* → *Camera optional pins*. Never tie a pin to 3.3V or GND while its GPIO is still set, since the firmware drives it. An existing `sdkconfig` keeps its previous values (defaults GPIO 1/2/47). Keep the parallel wires short (10-15 cm at most). The camera is optional: if initialization fails the log shows `OV2640 camera unavailable` and the robot keeps working. On success it logs `camera ready: PID 0x26, 640x480, frame buffers in PSRAM`.

Frame buffers need PSRAM, which the board defaults enable (`CONFIG_SPIRAM` at 80 MHz, octal mode in `sdkconfig.defaults.n16r8`, quad mode in `sdkconfig.defaults.supermini`). A `sdkconfig.<board>` created before PSRAM support keeps `SPIRAM` disabled; enable it in `idf.py menuconfig` (Component config → ESP PSRAM) or delete the file before building. Without PSRAM the firmware falls back to a single 320x240 frame in internal RAM.

The OV2640 can instead live on a separate ESP32S3-CAM or AI-Thinker ESP32-CAM board on the gimbal that only needs 5V and GND. Select it in `idf.py menuconfig` → *Sesame robot* → *Camera* → *ESP32-CAM camera module*, and enter the same 32-hex-digit pairing key as the module under *Sesame camera link (ESP32-CAM slave)*. In that mode the local camera is not initialized (the DVP GPIOs stay free), `main/camera_link.cpp` pushes the robot's Wi-Fi credentials to the module over an encrypted ESP-NOW link once the robot itself has joined the network, BLE `wifi.status` and `/api/status` report the module's address as `camIp`, `/capture` answers with a 307 redirect to the module, and the serial `camera` command prints the link state. The BLE provisioning operation `cam.ota` (paired link only) makes the robot grant the module one firmware upload over the same encrypted link; the App uses it to update the module over Wi-Fi. The link protocol is shared with the module firmware through `../components/sesame_camlink`. Wiring, power, pairing and flashing are in [`../espidf-cam/README.md`](../espidf-cam/README.md); this mode is not yet hardware-verified.

Test from the serial console with `camera` (prints the frame size and JPEG length) and `flash 1` / `flash 0`, or open `http://<robot-ip>/capture` in a browser. Live video is served as MJPEG at `http://<robot-ip>:81/stream` by a separate HTTP server, so a running stream never blocks the H5 page on port 80. That server has one worker: a second viewer waits until the first disconnects, and a viewer that stops reading is dropped after 3 s. The Sesame App's camera page uses this endpoint. While a stream runs, the log prints `stream: <fps> fps, <size> KB/frame, capture <ms> ms, send <ms> ms` every 5 s: a large `capture` time means the sensor limits the frame rate (often dim light lengthening exposure), a large `send` time means Wi-Fi does. `sdkconfig.defaults` raises the TCP send buffer to 34560 bytes (`CONFIG_LWIP_TCP_SND_BUF_DEFAULT`) and the Wi-Fi TX block-ack window to 16 for this stream; an existing `sdkconfig` keeps its old values. The breakout is mounted upside down, so the firmware rotates photos by 180 degrees (vertical flip plus horizontal mirror in the sensor). Change this in `idf.py menuconfig` → *Sesame robot* → *Flip camera image vertically* / *Mirror camera image horizontally*. If the image has the right shapes but garbled colours or noise, check the D0-D7 order; if capture times out, check `PCLK`, `VS` and `HREF`.

## Build and flash

Install ESP-IDF 6.1 or later, then run from this directory:

```sh
idf.py set-target esp32s3
idf.py build
idf.py -p PORT flash monitor
```

Replace `PORT` with the serial port of the ESP32-S3. The SuperMini appears as a USB-Serial-JTAG port (`/dev/cu.usbmodem*` on macOS); logs and console commands both use it. If no port appears, hold BOOT while plugging in USB to enter download mode, and press RESET after flashing to start the firmware. The expected log is `PCA9685 ready`; all channels remain disabled until a command is entered. If I2C initialization fails, the log shows `PCA9685 unavailable`; BLE, Wi-Fi and the face still start, but every motion command fails and the App's self-test reports `driver_unavailable`. Disconnect power and verify the four logic wires and the PCA9685 address before retrying.

With `SESAME_BOARD=n16r8` the project uses a 16 MB flash layout with 4 MB factory and OTA application slots (`partitions.csv`); with `supermini` it uses the 4 MB layout in `partitions_4mb.csv`. Because the partition table differs per board, use the full `flash` command above rather than flashing only the application image.

## Servo pulse range

Logical joint angles 0-180 map linearly onto a servo pulse range chosen in `idf.py menuconfig` → *Sesame robot* → *Servo model*:

| Option | Range | 90 degrees |
|---|---|---|
| Tower Pro SG90 / MG90S (default) | 500-2500 us | 1500 us (servo centre) |
| Original Sesame calibration | 732-2929 us | 1830 us |
| Custom | set in menuconfig | midpoint |

The boot log prints the active range (`servo pulse range 500-2500 us`). The original range drives SG90 servos past their end stop above about 145 degrees; 18 of the 19 motions use 180 degrees on some joint, so the servos stall, may strip the printed spline or brown out the supply. Changing the range moves every joint. After flashing a different range:

1. Remove the legs so every shaft turns freely, power the servos and send `rest` (all joints 90 degrees).
2. Re-seat each femur parallel to the body and each foot horizontal, pointing outward; do not tighten the screws yet.
3. Alternate `stand` and `rest`. If a servo buzzes, heats up or stops short, send `rest` or disconnect servo power immediately.
4. Tighten the screws gently. Replace printed parts whose spline has been rounded off.
5. At stand the knees sit at 0 or 180 degrees, the ends of the servo's travel. If one stops a few degrees short and buzzes, limit it with `limit <joint> <min> <max>` or correct it with `trim` (both reset on reboot for now).

Rest and stand (also the stand at the start and end of each motion), `set-joint`, `all` and the joint test glide every moving leg joint from its last angle to the target together instead of jumping at the servo's full speed, peaking at 300 degrees per second (`idf.py menuconfig` → *Sesame robot* → *Leg servo peak speed for pose changes*; 0 makes them jump too). Walking, turning and gesture frames still jump with the stagger set on the H5 page, because their coordination depends on that timing. A joint whose output is off (after boot or `off`) has no known position, so its first command still jumps, one joint at a time; send `rest` with the legs near 90 degrees first. After changing the speed, rerun `tools/motion_timeline/export.sh` with `CONFIG_SESAME_SERVO_MAX_SPEED_DPS` updated in `tools/motion_timeline/stubs/sdkconfig.h`, so the App's motion timelines match.

This calibration change affects every robot flashed with this firmware; it has been build-tested only, not verified on hardware.

## H5 control

The firmware no longer starts its own access point. After provisioning Wi-Fi from the App (see below):

1. Read the robot's address in the App's Wi-Fi page or the serial log (`connected, IP ...`).
2. Open `http://<robot-ip>` from a device on the same network.
3. Use the direction pad, pose buttons, manual motor sliders, or a browser-supported gamepad.

The implemented HTTP surface is:

```text
GET  /cmd?go=forward
GET  /cmd?stop=1
GET  /cmd?pose=wave
GET  /cmd?motor=1&value=90
GET  /getSettings
GET  /setSettings?frameDelay=100&walkCycles=10&motorCurrentDelay=20
GET  /api/status
GET  /capture                 JPEG snapshot; /capture?flash=1 lights the fill LEDs
GET  :81/stream               MJPEG live video (multipart/x-mixed-replace)
POST /api/command             {"command":"dance"}
POST /api/command             {"face":"happy"}
POST /api/command             {"command":"wave","face":"happy"}
POST /api/drive               {"move":"forward"}   hold-to-walk; also backward, left, right, stop
POST /api/gimbal              {"pan":90,"tilt":90} same fields as the BLE gimbal operation
```

`GET /api/status` reports `currentFace`, `camera` (whether the OV2640 initialized), the gimbal angles `pan`/`tilt` and `joints`, the eight logical joint angles in channel order `R1 R2 L1 L2 R4 R3 L3 L4` (`-1` while an output is off, as in the BLE `joints` event). On boards with a BQ25798 charger it also has `battery`, an object with the fields of the BLE `battery` event. While the battery is critical, motion and gimbal requests answer 503 with `{"error":"电量过低，请先充电","code":"battery_low"}`.

`POST /api/drive` is for remote cockpits such as the [Quest VR cockpit](../../software/sesame-cockpit/README.md). A move walks continuously (not the configured number of gait cycles) until `stop`, another command, or 600 ms pass without the same move being posted again; repeating the current move only refreshes that deadline, so the gait keeps going without restarting. A client that crashes or loses Wi-Fi therefore stops the robot within 600 ms. The watchdog only stops the walk it started, so a command from the App in the meantime is left alone. `POST /api/gimbal` accepts the fields of the BLE `gimbal` operation (`pan`/`tilt`, `dpan`/`dtilt`, `vpan`/`vtilt`, `track`) and answers `{"pan":..,"tilt":..}`, or `{"error":"bad_request"}` (400) / `{"error":"driver_unavailable"}` (503). Motion commands automatically select their legacy face. A face-only API request changes the display without moving any servo, while a request containing both fields uses the supplied face as an override for that motion.

`GET /api/wifi/status` reports the real station state. Scanning and connecting over HTTP are not supported (`/api/wifi/scan` and `/api/wifi/connect` answer 501): provision Wi-Fi from the App over BLE.

## Wi-Fi provisioning over BLE

Wi-Fi is station-only (2.4 GHz). The App provisions it through a separate BLE service (`...0010`, see [docs/ble-protocol.md](../../docs/ble-protocol.md)) whose characteristics require an encrypted, MITM-protected link: the first access starts LE Secure Connections pairing, the robot shows a random six-digit passkey on the display (and logs `BLE pairing passkey: NNNNNN`), and the user types it into the phone's pairing prompt. Bonds are stored in NVS (`CONFIG_BT_NIMBLE_NVS_PERSIST`), so pairing happens once per phone.

The Wi-Fi driver stores the credentials in NVS and the robot reconnects at boot, retrying every 10 s after a working network drops. A newly provisioned network that fails three times is reported as failed (e.g. wrong password) and not retried until new credentials arrive. The control service remains unauthenticated, as before.

`sdkconfig.defaults` enables `CONFIG_BT_NIMBLE_NVS_PERSIST`; an existing `sdkconfig` keeps its old value, so enable it in `idf.py menuconfig` (Component config → Bluetooth → NimBLE Options → Persist the BLE Bonding keys in NVS) or delete `sdkconfig` before building. The credentials are stored unencrypted in NVS; enable flash and NVS encryption for products that leave your hands.

## BLE App control

The ESP32-S3 also advertises a BLE peripheral named `Sesame-XXXX` (the last two bytes of its Bluetooth MAC) with the Sesame Control Service `d9f8b3f0-2c1a-4d4e-9a40-17c3e5310001`. Requests are JSON objects such as `{"id":1,"op":"control","command":"forward"}`, with the same command and face semantics as `POST /api/command`; each request is answered by a JSON notification. The full specification is in [docs/ble-protocol.md](../../docs/ble-protocol.md).

The `selftest` operation reads back the PCA9685 prescale and each channel's PWM registers, and `wiggle` swings one joint ±20° around its current angle so a person can confirm it moves. The same electrical check is available on the serial console as `selftest`. SG90 servos give no feedback, so the firmware alone cannot detect an unplugged or failed servo.

While a client is subscribed, the firmware also streams a `joints` event with the last commanded logical angle of all eight servos (checked every 50 ms, sent on change) so the App's 3D model can mirror the robot. These are commanded angles, not measured positions.

## Battery (V4.0 board)

`main/power_monitor.cpp` reads the BQ25798 charger on the V4.0 distribution board once a second over the PCA9685's I2C bus (address 0x6B). Boards without it (V3, SuperMini wiring) skip it at boot. The firmware does not change any charge setting; it only feeds the charger's watchdog, turns on battery discharge-current sensing (EN_IBAT) and runs one-shot ADC conversions, and the charger returns to its defaults 40 s after the ESP32 stops.

`main/battery_estimator.cpp` turns the readings into a percentage (rest voltage = battery voltage − current × 0.2 Ω, smoothed, then a typical Li-ion open-circuit curve) and a level. Below 3.60 V per cell at rest the level is `low` (a warning only). Below 3.40 V per cell at rest, or below 3.20 V per cell under load for three readings in a row on battery, it is `critical`: the firmware stops, turns every servo (legs and gimbal) off, shows the `sleepy` face and refuses motion, `wiggle` and gimbal requests over BLE, H5 and serial until the battery rests above 3.65 V per cell again. `stop` and `off` still work. The thresholds and the 0.2 Ω pack resistance are estimates that have not been checked on hardware. The pack's own protection board remains the real cutoff.

The serial `battery` command (also part of `status`) prints the readings, BLE has the `battery` operation and event, and `GET /api/status` includes them. `tools/power_test/run.sh` tests the estimator on the host with a C++17 compiler.

Only one phone can be connected at a time. A BLE disconnect submits `stop` automatically. This software stop is not a substitute for disconnecting servo power in an emergency.

`sdkconfig.defaults` enables NimBLE, but an existing `sdkconfig` keeps its previous values. If your `sdkconfig` predates BLE support, delete `sdkconfig` (or enable Bluetooth → NimBLE in `idf.py menuconfig`), then run `idf.py fullclean build`. After flashing, the serial monitor should show `BLE advertising as Sesame-XXXX`. If BLE fails to start, Wi-Fi/H5 control continues and the log shows `BLE control unavailable`.

## Motion timelines for the App

`tools/motion_timeline/export.sh` compiles `main/motion_controller.cpp` for the host with stubbed FreeRTOS/ESP-IDF headers, runs every named motion against a virtual clock, and writes each servo write and face change to `app/flutter_sesame/assets/motions/motions.json`. The App's 3D model replays these timelines, so re-run the script after changing any motion sequence or the default timing. It needs only a C++20 compiler (`c++`); no ESP-IDF environment.

`tools/rps_faces/generate.py` renders the rock-paper-scissors faces (`rps_rock`, `rps_scissors`, `rps_paper`) that the App's game shows on the OLED, and rewrites their block in `firmware/face-bitmaps.h`. It needs macOS fonts and Pillow. After changing any face, rebuild the App viewer (`npm run build` in `app/flutter_sesame/web_viewer`) so `faces.json` matches the firmware.

## Serial control

Logical gimbal angles grow to the robot's left (pan) and upward (tilt); *Reverse tilt direction* is on by default to match the current gimbal. If an App arrow moves the wrong way, toggle *Reverse pan direction* or *Reverse tilt direction* in the *Camera gimbal* menu; an existing `sdkconfig` keeps its previous values.

The console accepts joint names or joint indexes 0--7 (in the order above, not PCA9685 channel numbers: `1 90` drives R2 on CH2). Calibration settings are currently volatile and reset on reboot.

```text
R1 90                 # set one joint; "0 90" is equivalent
trim R1 -3            # add a per-joint logical offset
limit R1 20 160       # constrain commands before applying trim
reverse R1 1          # reverse physical direction
all 90                # move all joints with 20 ms staggering
facestyle color       # colour faces (TFT); "facestyle classic" for the bitmaps
rest                  # all joints at 90 degrees
stand                 # V3.1 stand pose
forward               # ten interruptible gait cycles
backward
left
right
wave                   # also: dance, swim, point, pushup, bow, cute
                        # freaky, worm, shake, shrug, dead, crab
camera                 # capture one JPEG frame and print its size
flash 1                # camera fill light on (flash 0: off)
stop                   # interrupt the active motion and return to stand
off                    # disable every leg servo output
gimbal 90 90           # move the camera gimbal smoothly: pan (base) and tilt (camera), 90 90 = center
gimbal off             # disable the two gimbal outputs
status
face happy              # change only the OLED face
idle                    # idle face with randomized blinking
```

`stop`, `off`, or any new motion command replaces the pending command and is observed between servo writes and motion-frame waits. Mechanical emergency power removal remains the only guaranteed stop if the MCU, I2C bus, or servo electronics fail.

## Migration order

1. Calibrate all eight joints and verify `rest`, `stand`, and each gait with the robot supported off the ground.
2. Persist calibration in NVS and add automated motion-table tests.
3. Validate the four-wire SPI OLED on hardware, then add station-mode Wi-Fi provisioning and captive-portal DNS.
4. Add XiaoZhi as an ESP-IDF dependency and expose the shared motion-command interface through MCP.

The Arduino implementation remains in the sibling `firmware/` files solely as a behavior reference until this ESP-IDF project reaches feature parity. Do not run both firmware stacks on the same board.

## Distro V4.1 电池板

[Distro V4.1](../../hardware/pcb/distro-v4.1/README.md) 不含板上充电。USB-C 仅数据，烧录必须接入 2S 电池并打开电源开关；首次测试拔掉舵机。电池拔下用匹配的外置 2S 充电器充电。

PowerMonitor 优先识别 V4.0 BQ25798（0x6B），否则识别 V4.1 INA226（0x41，R24=10mΩ）。V4.1 保留电压、电流和低电量停舵机功能，不占额外 GPIO；USB 状态表示是否由 USB 供电，V4.1 始终为 false，并不表示是否插了数据线。充电状态始终为 None，充电器温度及其故障寄存器不再适用。没有烧录适配固件时，旧驱动不能检测 V4.1 电量。

验证：`tools/power_test/run.sh` 检查电量估算与 INA226 的电压/电流换算、极性和异常读数。编译不等于已经在实物上完成 I2C、低电压停机或 USB 枚举验证。
