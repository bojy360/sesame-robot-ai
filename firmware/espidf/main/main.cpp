#include <cstdio>
#include <cstring>

#include "art_store.hpp"
#include "camera_controller.hpp"
#include "camera_link.hpp"
#include "camera_screen.hpp"
#include "face_controller.hpp"
#include "gimbal_controller.hpp"
#include "ble_controller.hpp"
#include "motion_controller.hpp"
#include "oled_display.hpp"
#include "ota_updater.hpp"
#include "power_monitor.hpp"
#include "servo_controller.hpp"
#include "web_controller.hpp"
#include "wifi_manager.hpp"

extern "C" {
#if CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG
#include "driver/usb_serial_jtag.h"
#include "driver/usb_serial_jtag_vfs.h"
#endif
#include "esp_err.h"
#include "esp_log.h"
#include "esp_ota_ops.h"
#include "freertos/FreeRTOS.h"
#include "nvs_flash.h"
#include "freertos/task.h"
}

namespace {

constexpr char kLogTag[] = "sesame";

sesame::ServoController servo_controller;
sesame::GimbalController gimbal_controller(servo_controller);
sesame::OledDisplay oled_display;
sesame::FaceController face_controller(oled_display);
sesame::ArtStore art_store;
sesame::OtaUpdater ota_updater;
sesame::MotionController motion_controller(servo_controller, face_controller, &art_store);
sesame::WifiManager wifi_manager;
sesame::CameraController camera_controller;
#ifdef CONFIG_SESAME_CAMERA_REMOTE
constexpr bool kRemoteCamera = true;
sesame::CameraLink camera_link(wifi_manager);
sesame::CameraLink* const kCameraLink = &camera_link;
#else
constexpr bool kRemoteCamera = false;  // OV2640 wired to this board
sesame::CameraLink* const kCameraLink = nullptr;
#endif
sesame::PowerMonitor power_monitor(motion_controller, gimbal_controller);
sesame::CameraScreen camera_screen(oled_display, face_controller, camera_controller, kCameraLink);
sesame::WebController web_controller(motion_controller, face_controller, servo_controller,
                                     gimbal_controller, wifi_manager, camera_controller,
                                     power_monitor, kCameraLink);
sesame::BleController ble_controller(motion_controller, face_controller, servo_controller,
                                     gimbal_controller, wifi_manager, power_monitor,
                                     camera_screen, kCameraLink, &art_store, &ota_updater);

void PrintHelp() {
    std::puts(
        "Commands:\n"
        "  rest | stand | forward | backward | left | right | stop | off\n"
        "  wave | dance | swim | point | pushup | bow | cute | freaky\n"
        "  worm | shake | shrug | dead | crab\n"
        "  face <name>               Show a face without moving\n"
        "  facestyle [classic|color] Show or switch the face set (color: TFT only)\n"
        "  idle                      Enter the idle face/blink state\n"
        "  <joint|0-7> <angle>       Set one joint, e.g. R1 90 or 0 90\n"
        "  all <angle>               Set all joints with current staggering\n"
        "  trim <joint> <-90..90>    Set volatile subtrim\n"
        "  limit <joint> <min> <max> Set volatile logical angle limits\n"
        "  reverse <joint> <0|1>     Set volatile direction reversal\n"
        "  gimbal <pan> <tilt>       Point the camera gimbal (90 90 = center)\n"
        "  gimbal off                Disable the gimbal servos\n"
        "  status                     Show controller state and calibration\n"
        "  battery                    Show the BQ25798 battery and charger readings\n"
        "  selftest                   Check servo PWM driver and leg channels\n"
        "  camera                     Capture one JPEG frame (or show the ESP32-CAM link)\n"
        "  flash <0|1>                Switch the camera fill light\n"
        "  help");
}

void PrintCameraLink() {
    if constexpr (kRemoteCamera) {
        const sesame::CameraLinkStatus camera = kCameraLink->status();
        std::printf("camera module: %s, wifi=%s ssid='%s' ip=%s rssi=%d\n",
                    camera.online ? "online" : "offline",
                    sesame::camlink::CameraWifiStateName(camera.state), camera.ssid,
                    camera.ip[0] ? camera.ip : "-", camera.rssi);
    }
}

void PrintBattery() {
    if (!power_monitor.present()) {
        std::puts("battery: no BQ25798 charger on this board");
        return;
    }
    const sesame::PowerStatus power = power_monitor.status();
    if (!power.valid) {
        std::puts("battery: no reading");
        return;
    }
    std::printf("battery: %s %u%% %umV %dmA (%us) charge=%s level=%s%s\n",
                power.battery ? "present" : "absent", power.percent, power.battery_mv,
                power.battery_ma, power.cells, sesame::ChargeStateName(power.charge),
                sesame::BatteryLevelName(power.level),
                motion_controller.power_locked() ? " motion-locked" : "");
    std::printf("usb=%s vbus=%umV sys=%umV charger=%dC faults=0x%04X\n",
                power.usb ? "yes" : "no", power.usb_mv, power.system_mv, power.charger_temp_c,
                power.faults);
}

void PrintStatus() {
    std::printf("motion=%s face=%s %s=%s oled=%s camera=%s\n",
                motion_controller.CurrentCommandName(), face_controller.CurrentFaceName(),
                servo_controller.DriverName(),
                servo_controller.ready() ? "ready" : "not-ready",
                face_controller.ready() ? "ready" : "not-ready",
                kRemoteCamera ? "esp32-cam"
                : camera_controller.ready() ? "ready" : "not-ready");
    if (kRemoteCamera) PrintCameraLink();
    for (size_t i = 0; i < sesame::kJointCount; ++i) {
        const auto joint = static_cast<sesame::Joint>(i);
        const sesame::ServoCalibration calibration = servo_controller.GetCalibration(joint);
        std::printf("%u %-2s angle=%d trim=%d limits=%u..%u reversed=%s\n",
                    static_cast<unsigned>(i), sesame::JointName(joint),
                    servo_controller.LastLogicalAngle(joint), calibration.trim_degrees,
                    calibration.min_angle, calibration.max_angle,
                    calibration.reversed ? "yes" : "no");
    }
    std::printf("gimbal pan=%d tilt=%d\n",
                servo_controller.GimbalAngle(sesame::GimbalAxis::Pan),
                servo_controller.GimbalAngle(sesame::GimbalAxis::Tilt));
    PrintBattery();
}

bool SubmitNamedMotion(const char* line) {
    sesame::MotionCommand command;
    if (!sesame::ParseMotionCommand(line, &command)) return false;
    const sesame::MotionRequest request{command, sesame::Joint::R1, 90};
    const esp_err_t error = motion_controller.Submit(request);
    if (error == ESP_ERR_NOT_ALLOWED) {
        ESP_LOGE(kLogTag, "battery too low to move; charge it first (see `battery`)");
    } else if (error != ESP_OK) {
        ESP_LOGE(kLogTag, "submit failed: %s", esp_err_to_name(error));
    }
    return true;
}

void HandleConsoleLine(char* line) {
    line[strcspn(line, "\r\n")] = '\0';
    if (line[0] == '\0') return;
    if (SubmitNamedMotion(line)) return;
    if (strcasecmp(line, "help") == 0) {
        PrintHelp();
        return;
    }
    if (strcasecmp(line, "status") == 0) {
        PrintStatus();
        return;
    }
    if (strcasecmp(line, "battery") == 0) {
        PrintBattery();
        return;
    }
    if (strcasecmp(line, "selftest") == 0) {
        const sesame::ServoSelfTestResult result = servo_controller.SelfTest();
        std::printf("%s=%s\n", servo_controller.DriverName(), result.driver_ok ? "ok" : "FAIL");
        for (size_t i = 0; i < sesame::kJointCount; ++i) {
            std::printf("%u %-2s %s\n", static_cast<unsigned>(i),
                        sesame::JointName(static_cast<sesame::Joint>(i)),
                        (result.channel_ok_mask >> i) & 1 ? "ok" : "FAIL");
        }
        return;
    }
    if (strcasecmp(line, "camera") == 0 && kRemoteCamera) {
        PrintCameraLink();
        return;
    }
    if (strcasecmp(line, "camera") == 0) {
        const esp_err_t error = camera_controller.CaptureJpeg(
            [](const camera_fb_t& frame, void*) {
                std::printf("camera: %ux%u JPEG, %u bytes\n", static_cast<unsigned>(frame.width),
                            static_cast<unsigned>(frame.height),
                            static_cast<unsigned>(frame.len));
                return ESP_OK;
            },
            nullptr);
        if (error != ESP_OK) std::printf("camera: %s\n", esp_err_to_name(error));
        return;
    }
    if (strcasecmp(line, "flash 0") == 0 || strcasecmp(line, "flash 1") == 0) {
        std::printf("flash: %s\n", esp_err_to_name(camera_controller.SetFlash(line[6] == '1')));
        return;
    }
    if (strcasecmp(line, "camscreen 0") == 0 || strcasecmp(line, "camscreen 1") == 0) {
        std::printf("camscreen: %s\n",
                    esp_err_to_name(camera_screen.SetEnabled(line[10] == '1')));
        return;
    }
    if (strcasecmp(line, "idle") == 0) {
        std::printf("idle: %s\n", esp_err_to_name(face_controller.EnterIdle()));
        return;
    }
    if (strcasecmp(line, "gimbal off") == 0) {
        std::printf("gimbal: %s\n", esp_err_to_name(gimbal_controller.Off()));
        return;
    }
    if (strncasecmp(line, "gimbal ", 7) == 0) {
        int pan = 0;
        int tilt = 0;
        if (sscanf(line + 7, "%d %d", &pan, &tilt) == 2 && pan >= 0 && pan <= 180 &&
            tilt >= 0 && tilt <= 180) {
            // Moves smoothly; `status` shows where it ended up.
            esp_err_t error = gimbal_controller.SetTarget(sesame::GimbalAxis::Pan, pan);
            if (error == ESP_OK) {
                error = gimbal_controller.SetTarget(sesame::GimbalAxis::Tilt, tilt);
            }
            std::printf("gimbal -> pan=%d tilt=%d: %s\n", pan, tilt, esp_err_to_name(error));
        } else {
            std::puts("usage: gimbal <pan 0-180> <tilt 0-180> | gimbal off");
        }
        return;
    }
    if (strcasecmp(line, "facestyle") == 0) {
        std::printf("face style: %s\n", sesame::FaceStyleName(face_controller.style()));
        return;
    }
    if (strncasecmp(line, "facestyle ", 10) == 0) {
        sesame::FaceStyle style;
        if (!sesame::ParseFaceStyle(line + 10, &style)) {
            std::puts("usage: facestyle [classic|color]");
            return;
        }
        std::printf("face style %s: %s\n", sesame::FaceStyleName(style),
                    esp_err_to_name(face_controller.SetStyle(style)));
        return;
    }
    if (strncasecmp(line, "face ", 5) == 0) {
        const char* name = line + 5;
        while (*name == ' ') ++name;
        std::printf("face %s: %s\n", name,
                    esp_err_to_name(face_controller.SetFace(name)));
        return;
    }

    char first[16] = {};
    char second[16] = {};
    int first_value = 0;
    int second_value = 0;
    if (sscanf(line, "%15s %15s", first, second) == 2) {
        sesame::Joint joint;
        if (strcasecmp(first, "all") == 0 && sscanf(line, "%*s %d", &first_value) == 1 &&
            first_value >= 0 && first_value <= 180) {
            motion_controller.Submit(
                {sesame::MotionCommand::SetAll, sesame::Joint::R1,
                 static_cast<int16_t>(first_value)});
            return;
        }
        if (strcasecmp(first, "trim") == 0 && sesame::ParseJoint(second, &joint) &&
            sscanf(line, "%*s %*s %d", &first_value) == 1) {
            auto calibration = servo_controller.GetCalibration(joint);
            calibration.trim_degrees = static_cast<int16_t>(first_value);
            const esp_err_t error = servo_controller.SetCalibration(joint, calibration);
            std::printf("trim %s: %s\n", sesame::JointName(joint), esp_err_to_name(error));
            return;
        }
        if (strcasecmp(first, "limit") == 0 && sesame::ParseJoint(second, &joint) &&
            sscanf(line, "%*s %*s %d %d", &first_value, &second_value) == 2) {
            if (first_value < 0 || first_value > 180 || second_value < 0 || second_value > 180) {
                std::puts("limits must be within 0..180");
                return;
            }
            auto calibration = servo_controller.GetCalibration(joint);
            calibration.min_angle = static_cast<uint8_t>(first_value);
            calibration.max_angle = static_cast<uint8_t>(second_value);
            const esp_err_t error = servo_controller.SetCalibration(joint, calibration);
            std::printf("limits %s: %s\n", sesame::JointName(joint), esp_err_to_name(error));
            return;
        }
        if (strcasecmp(first, "reverse") == 0 && sesame::ParseJoint(second, &joint) &&
            sscanf(line, "%*s %*s %d", &first_value) == 1 &&
            (first_value == 0 || first_value == 1)) {
            auto calibration = servo_controller.GetCalibration(joint);
            calibration.reversed = first_value == 1;
            const esp_err_t error = servo_controller.SetCalibration(joint, calibration);
            std::printf("reverse %s: %s\n", sesame::JointName(joint), esp_err_to_name(error));
            return;
        }
        if (sesame::ParseJoint(first, &joint) && sscanf(line, "%*s %d", &first_value) == 1 &&
            first_value >= 0 && first_value <= 180) {
            motion_controller.Submit(
                {sesame::MotionCommand::SetJoint, joint, static_cast<int16_t>(first_value)});
            return;
        }
    }
    std::printf("Unknown or invalid command: %s\n", line);
    PrintHelp();
}

}  // namespace

extern "C" void app_main(void) {
#if CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG
    // The SuperMini's only USB port is the chip's USB-Serial-JTAG; reading
    // console commands from it needs the driver instead of the default VFS.
    usb_serial_jtag_driver_config_t usb_config = USB_SERIAL_JTAG_DRIVER_CONFIG_DEFAULT();
    if (usb_serial_jtag_driver_install(&usb_config) == ESP_OK) {
        usb_serial_jtag_vfs_use_driver();
    }
#endif
#ifdef SESAME_BOARD_NAME
    ESP_LOGI(kLogTag, "board %s", SESAME_BOARD_NAME);
#endif
    // Keep provisioning and diagnostics available after servo driver errors.
    const esp_err_t servo_error = servo_controller.Initialize();
    if (servo_error != ESP_OK) {
        ESP_LOGW(kLogTag, "%s unavailable; motion commands will fail: %s",
                 servo_controller.DriverName(), esp_err_to_name(servo_error));
    }
    if (servo_error == ESP_OK) {
        ESP_ERROR_CHECK_WITHOUT_ABORT(gimbal_controller.Start());
    }
    // NVS holds the face style, Wi-Fi credentials and BLE bonds. WifiManager
    // initialises it again, which is a no-op once it is up.
    esp_err_t nvs_error = nvs_flash_init();
    if (nvs_error == ESP_ERR_NVS_NO_FREE_PAGES || nvs_error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK_WITHOUT_ABORT(nvs_flash_erase());
        nvs_error = nvs_flash_init();
    }
    ESP_ERROR_CHECK_WITHOUT_ABORT(nvs_error);
    const esp_err_t face_error = face_controller.Start();
    if (face_error != ESP_OK) {
        ESP_LOGW(kLogTag, "OLED face system unavailable; robot control continues: %s",
                 esp_err_to_name(face_error));
    }
    // The camera is optional: a missing or miswired OV2640 only disables photos.
    // An ESP32-CAM module needs no local camera; it is linked after Wi-Fi starts.
    const esp_err_t camera_error =
        kRemoteCamera ? ESP_OK : camera_controller.Initialize();
    if (camera_error != ESP_OK) {
        ESP_LOGW(kLogTag, "OV2640 camera unavailable; robot control continues: %s",
                 esp_err_to_name(camera_error));
    }
    ESP_ERROR_CHECK_WITHOUT_ABORT(art_store.Start());
    ESP_ERROR_CHECK(motion_controller.Start());
    if (const auto bus = servo_controller.bus(); bus != nullptr) {
        const esp_err_t power_error = power_monitor.Start(bus);
        if (power_error != ESP_OK && power_error != ESP_ERR_NOT_FOUND) {
            ESP_LOGW(kLogTag, "battery monitor unavailable: %s", esp_err_to_name(power_error));
        }
    }
    // Wi-Fi is station-only and provisioned over BLE; the robot stays
    // controllable over BLE and serial if it is unavailable.
    const esp_err_t wifi_error = wifi_manager.Start();
    if (wifi_error == ESP_OK) {
        if constexpr (kRemoteCamera) {
            const esp_err_t link_error = kCameraLink->Start();
            if (link_error != ESP_OK) {
                ESP_LOGW(kLogTag, "ESP32-CAM link unavailable; robot control continues: %s",
                         esp_err_to_name(link_error));
            }
        }
        ESP_ERROR_CHECK_WITHOUT_ABORT(web_controller.Start());
    } else {
        ESP_LOGW(kLogTag, "Wi-Fi unavailable; H5 control disabled: %s",
                 esp_err_to_name(wifi_error));
    }
    const esp_err_t ble_error = ble_controller.Start();
    if (ble_error != ESP_OK) {
        ESP_LOGW(kLogTag, "BLE unavailable; serial control continues: %s",
                 esp_err_to_name(ble_error));
    } else {
        // Confirm the booted OTA image once core subsystems and BLE are up.
        esp_ota_mark_app_valid_cancel_rollback();
    }

    ESP_LOGI(kLogTag,
             "Sesame controller ready. Servo outputs are OFF; type 'rest' or 'stand' to move.");
    ESP_LOGI(kLogTag, "Control over BLE with the Sesame App; provision Wi-Fi from the App to use the H5 page");
    PrintHelp();

    char line[96];
    while (true) {
        if (fgets(line, sizeof(line), stdin) != nullptr) {
            HandleConsoleLine(line);
        } else {
            clearerr(stdin);
            vTaskDelay(pdMS_TO_TICKS(20));
        }
    }
}
