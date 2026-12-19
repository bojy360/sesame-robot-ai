#pragma once

namespace sesame {

// The last crash's core dump summary, so a module without a serial cable
// can still say why it restarted. Call once at boot: it reads the dump the
// panic handler saved to the `coredump` partition, keeps a JSON summary for
// GET /status and erases the dump so the next crash is reported fresh.
void LoadCrashReport();

// `{"task":..,"pc":..,"cause":..,"vaddr":..,"bt":[..],"corrupted":..}`,
// or `null` when the previous run did not crash. Decode the addresses with
// `xtensa-esp32-elf-addr2line -pfiaC -e build/sesame_cam.elf <pc> <bt...>`
// (`xtensa-esp32s3-elf-addr2line` on the ESP32S3-CAM) against the ELF of the
// firmware that crashed.
const char* CrashReportJson();

}  // namespace sesame
