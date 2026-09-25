# Sesame ESP-IDF Firmware

This is the replacement firmware path for the Arduino sketch. It targets the ESP32-S3 and keeps robot control, networking, and future XiaoZhi AI work in one ESP-IDF/C++ project.

## Current milestone

The project initializes I2C on GPIO 8 (SDA) and GPIO 9 (SCL), configures a PCA9685 at address `0x40` for 50 Hz PWM, and safely commands channel 0 to 90 degrees. It is intentionally a hardware bring-up milestone, not yet a feature-complete replacement for the Arduino controller.

Wire the PCA9685 `VCC` to ESP32-S3 3.3V, `GND` to ESP32-S3 GND, `SDA` to GPIO 8, and `SCL` to GPIO 9. Feed the servo rail through PCA9685 `V+` from a separate regulated 5V supply; all grounds must be common. Test with the servo horn and mechanical linkage removed.

## Build and flash

Install ESP-IDF 6.1 or later, then run from this directory:

```sh
idf.py set-target esp32s3
idf.py build
idf.py -p PORT flash monitor
```

Replace `PORT` with the serial port of the ESP32-S3. The expected log is `PCA9685 ready`; if I2C initialization fails, disconnect power and verify the four logic wires and the PCA9685 address before retrying.

## Migration order

1. Verify PCA9685 CH0 movement, then add CH1--CH7 and calibrated limits.
2. Port motion sequences into a `sesame_motion` ESP-IDF component.
3. Port Wi-Fi/AP, HTTP controls, OLED, and the existing animation/UI features.
4. Add XiaoZhi as an ESP-IDF dependency and expose motion functions through its MCP interface.

The Arduino implementation remains in the sibling `firmware/` files solely as a behavior reference until this ESP-IDF project reaches feature parity. Do not run both firmware stacks on the same board.
