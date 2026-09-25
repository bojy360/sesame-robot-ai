# Sesame ESP-IDF Firmware

This is the replacement firmware path for the Arduino sketch. It targets the ESP32-S3 and keeps robot control, networking, and future XiaoZhi AI work in one ESP-IDF/C++ project.

## Current milestone

The project initializes I2C on GPIO 8 (SDA) and GPIO 9 (SCL), configures a PCA9685 at address `0x40` for 50 Hz PWM, and provides the complete eight-servo motion layer. It includes the fixed V3.1 behavior mapping (`R1`, `R2`, `L1`, `L2`, `R4`, `R3`, `L3`, `L4` on channels 0--7), per-joint trim/direction/soft limits, staggered output, an interruptible FreeRTOS motion task, safe disabled startup, four-direction locomotion, and all legacy pose sequences. The original H5 controller is served from an ESP-IDF SoftAP and submits commands through the same motion queue as the serial console.

Wire the PCA9685 `VCC` to ESP32-S3 3.3V, `GND` to ESP32-S3 GND, `SDA` to GPIO 8, and `SCL` to GPIO 9. Feed the servo rail through PCA9685 `V+` from a separate regulated 5V supply; all grounds must be common. Test and calibrate one channel at a time with the servo horn and mechanical linkage removed before issuing whole-robot commands.

## Build and flash

Install ESP-IDF 6.1 or later, then run from this directory:

```sh
idf.py set-target esp32s3
idf.py build
idf.py -p PORT flash monitor
```

Replace `PORT` with the serial port of the ESP32-S3. The expected log is `PCA9685 ready`; all channels remain disabled until a command is entered. If I2C initialization fails, disconnect power and verify the four logic wires and the PCA9685 address before retrying.

The project targets the ESP32-S3 N16R8 and uses a 16 MB flash layout with 4 MB factory and OTA application slots. Because the partition table changed, use the full `flash` command above rather than flashing only the application image.

## H5 control

After flashing and rebooting:

1. Connect a phone or computer to Wi-Fi `Sesame-Controller`.
2. Enter password `12345678`.
3. Open `http://192.168.4.1` in a browser.
4. Use the direction pad, pose buttons, manual motor sliders, or a browser-supported gamepad.

The implemented HTTP surface is:

```text
GET  /cmd?go=forward
GET  /cmd?stop=1
GET  /cmd?pose=wave
GET  /cmd?motor=1&value=90
GET  /getSettings
GET  /setSettings?frameDelay=100&walkCycles=10&motorCurrentDelay=20
GET  /api/status
POST /api/command             {"command":"dance"}
```

Station-mode Wi-Fi scanning/provisioning and automatic captive-portal DNS are not migrated yet. The H5 page must currently be opened at `192.168.4.1`; its Wi-Fi settings panel reports that station provisioning is unavailable.

## Serial control

The console accepts joint names or channel indexes. Calibration settings are currently volatile and reset on reboot.

```text
R1 90                 # set one joint; "0 90" is equivalent
trim R1 -3            # add a per-joint logical offset
limit R1 20 160       # constrain commands before applying trim
reverse R1 1          # reverse physical direction
all 90                # move all joints with 20 ms staggering
rest                  # all joints at 90 degrees
stand                 # V3.1 stand pose
forward               # ten interruptible gait cycles
backward
left
right
wave                   # also: dance, swim, point, pushup, bow, cute
                        # freaky, worm, shake, shrug, dead, crab
stop                   # interrupt the active motion and return to stand
off                    # disable every PCA9685 output
status
```

`stop`, `off`, or any new motion command replaces the pending command and is observed between servo writes and motion-frame waits. Mechanical emergency power removal remains the only guaranteed stop if the MCU, I2C bus, or servo electronics fail.

## Migration order

1. Calibrate CH0--CH7 and verify `rest`, `stand`, and each gait with the robot supported off the ground.
2. Persist calibration in NVS and add automated motion-table tests.
3. Add station-mode Wi-Fi provisioning, captive-portal DNS, OLED, and face animation.
4. Add XiaoZhi as an ESP-IDF dependency and expose the shared motion-command interface through MCP.

The Arduino implementation remains in the sibling `firmware/` files solely as a behavior reference until this ESP-IDF project reaches feature parity. Do not run both firmware stacks on the same board.
