#include "master_link.hpp"

#include "diagnostics.hpp"

#include <cstring>

#include "sdkconfig.h"

extern "C" {
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "esp_wifi.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

using camlink::CameraWifiState;
using camlink::MessageType;

constexpr char kLogTag[] = "sesame_cam_link";
// Status LED: lit while the robot is linked and Wi-Fi is connected.
#if CONFIG_IDF_TARGET_ESP32S3
// emakefun: GPIO 2, yellow-green, active high. ESP32-S3-CAM V1.1: none (-1).
// GPIO 33-37 belong to the octal PSRAM on both.
constexpr int kLedGpio = CONFIG_SESAME_CAM_STATUS_LED_GPIO;
constexpr int kLedOnLevel = 1;
#else
// Red, on the back of the board, active low.
constexpr int kLedGpio = 33;
constexpr int kLedOnLevel = 0;
#endif
constexpr int64_t kStatusIntervalUs = 2 * 1000 * 1000;
// While linked, Hello doubles as a keep-alive: a robot that rebooted has
// forgotten us and must answer it before it can decrypt our Status again.
constexpr int64_t kKeepAliveIntervalUs = 5 * 1000 * 1000;
constexpr int64_t kSearchIntervalUs = 300 * 1000;
constexpr int64_t kLinkTimeoutUs = 20 * 1000 * 1000;
// Once provisioned, the module's Wi-Fi and video do not depend on the
// robot: a lost link never makes it leave a working network. Only right
// after boot, if the robot is not heard on the stored network within
// kBootListenUs, does it leave that network and hop channels, because the
// robot may have moved to another network meanwhile. At kBootSearchEndUs it
// rejoins its stored network, unless the robot has pushed a new one.
constexpr int64_t kBootListenUs = 10 * 1000 * 1000;
constexpr int64_t kBootSearchEndUs = 40 * 1000 * 1000;
// Without Wi-Fi the robot's channel is unknown: try each for ~1 s.
constexpr int kHellosPerChannel = 3;
constexpr uint8_t kMaxChannel = 13;

MasterLink* g_link = nullptr;

}  // namespace

esp_err_t MasterLink::Start() {
    if (!camlink::LoadKey(key_)) {
        ESP_LOGE(kLogTag,
                 "CONFIG_SESAME_CAMLINK_KEY must be 32 hex characters (idf.py menuconfig); "
                 "robot link disabled");
        return ESP_ERR_INVALID_ARG;
    }
    if (kLedGpio >= 0) {
        gpio_config_t led_config = {};
        led_config.pin_bit_mask = 1ULL << (kLedGpio >= 0 ? kLedGpio : 0);
        led_config.mode = GPIO_MODE_OUTPUT;
        ESP_RETURN_ON_ERROR(gpio_config(&led_config), kLogTag, "configure LED");
        SetLed(false);
    }
    ESP_RETURN_ON_ERROR(esp_wifi_get_mac(WIFI_IF_STA, own_mac_), kLogTag, "read MAC");
    NewChallenge();
    frames_ = xQueueCreate(8, sizeof(Frame));
    ESP_RETURN_ON_FALSE(frames_ != nullptr, ESP_ERR_NO_MEM, kLogTag, "create queue");
    g_link = this;
    ESP_RETURN_ON_ERROR(esp_now_init(), kLogTag, "initialize ESP-NOW");
    ESP_RETURN_ON_ERROR(esp_now_set_pmk(key_), kLogTag, "set PMK");
    ESP_RETURN_ON_ERROR(esp_now_register_recv_cb(OnReceive), kLogTag, "register receiver");
    ESP_RETURN_ON_ERROR(camlink::AddPeer(camlink::kBroadcast, nullptr), kLogTag,
                        "add broadcast peer");
    ESP_RETURN_ON_FALSE(xTaskCreate(Task, "master_link", 4096, this, 5, nullptr) == pdPASS,
                        ESP_ERR_NO_MEM, kLogTag, "create task");
    ESP_LOGI(kLogTag, "looking for the robot (" MACSTR ")", MAC2STR(own_mac_));
    return ESP_OK;
}

void MasterLink::OnReceive(const esp_now_recv_info_t* info, const uint8_t* data, int size) {
    // Runs in the Wi-Fi task: copy and hand off, never send from here.
    if (g_link == nullptr || size <= 0 || size > static_cast<int>(sizeof(Frame::data))) return;
    Frame frame;
    memcpy(frame.sender, info->src_addr, camlink::kMacLength);
    frame.size = static_cast<uint8_t>(size);
    memcpy(frame.data, data, size);
    xQueueSend(g_link->frames_, &frame, 0);
}

void MasterLink::Task(void* context) { static_cast<MasterLink*>(context)->Run(); }

void MasterLink::Run() {
    int64_t next_hello_us = 0;
    int64_t next_status_us = 0;
    int hellos_on_channel = 0;
    bool boot_search_done = false;
    while (true) {
        Frame frame;
        if (xQueueReceive(frames_, &frame, pdMS_TO_TICKS(100)) == pdTRUE) {
            Handle(frame);
            memset(&frame, 0, sizeof(frame));  // may hold a Wi-Fi password
        }
        const int64_t now = esp_timer_get_time();
        const bool linked = have_master_ && now - last_ack_us_ < kLinkTimeoutUs;
        if (g_diagnostics.robot_linked.exchange(linked) && !linked) {
            ++g_diagnostics.robot_link_losses;
            ESP_LOGW(kLogTag, "robot link lost");
        }
        if (!boot_search_done) {
            if (now >= kBootSearchEndUs) {
                boot_search_done = true;
                wifi_.Resume();  // no-op if the robot pushed a network
            } else if (!linked && now >= kBootListenUs && !g_diagnostics.streaming) {
                // Not on our network's channel: the search below hops.
                wifi_.Suspend();
            }
        }
        const bool wifi_connected = wifi_.status().state == CameraWifiState::Connected;
        SetLed(linked && wifi_connected);
        if (linked && now >= next_status_us) {
            SendStatus();
            next_status_us = now + kStatusIntervalUs;
        }
        if (now < next_hello_us) continue;
        if (!linked && !wifi_connected && ++hellos_on_channel > kHellosPerChannel) {
            hellos_on_channel = 1;
            channel_ = channel_ % kMaxChannel + 1;
            // Fails harmlessly while the station is scanning for its network.
            esp_wifi_set_channel(channel_, WIFI_SECOND_CHAN_NONE);
        }
        SendHello();
        next_hello_us = now + (linked ? kKeepAliveIntervalUs : kSearchIntervalUs);
    }
}

void MasterLink::Handle(const Frame& frame) {
    MessageType type;
    if (!camlink::Open(frame.data, frame.size, key_, frame.sender, &type)) return;
    if (type == MessageType::HelloAck) {
        HandleHelloAck(frame);
    } else if (type == MessageType::Credentials || type == MessageType::Forget ||
               type == MessageType::OtaGrant) {
        HandleCommand(frame, type);
    }
}

void MasterLink::HandleHelloAck(const Frame& frame) {
    const auto* ack = reinterpret_cast<const camlink::HelloAck*>(frame.data);
    if (memcmp(ack->camera, own_mac_, camlink::kMacLength) != 0 ||
        memcmp(ack->challenge, challenge_, camlink::kChallengeLength) != 0) {
        return;  // for another camera, or a replay
    }
    if (!have_master_ || memcmp(master_mac_, frame.sender, camlink::kMacLength) != 0) {
        if (have_master_) esp_now_del_peer(master_mac_);
        if (camlink::AddPeer(frame.sender, key_) != ESP_OK) {
            ESP_LOGW(kLogTag, "cannot register robot peer");
            return;
        }
        memcpy(master_mac_, frame.sender, camlink::kMacLength);
        have_master_ = true;
        ESP_LOGI(kLogTag, "linked to robot " MACSTR, MAC2STR(master_mac_));
    }
    last_ack_us_ = esp_timer_get_time();
    SendStatus();
}

void MasterLink::HandleCommand(const Frame& frame, MessageType type) {
    if (!have_master_ || memcmp(master_mac_, frame.sender, camlink::kMacLength) != 0) return;
    // Every command keeps the challenge just before the tag.
    const uint8_t* challenge =
        frame.data + frame.size - camlink::kTagLength - camlink::kChallengeLength;
    if (memcmp(challenge, challenge_, camlink::kChallengeLength) != 0) return;  // replay
    NewChallenge();
    if (type == MessageType::Forget) {
        wifi_.Forget();
    } else if (type == MessageType::OtaGrant) {
        // Updates over Wi-Fi are disabled: the module is flashed by cable.
        ESP_LOGW(kLogTag, "robot granted a firmware update; this firmware is flashed by cable only");
    } else {
        camlink::Credentials credentials;
        memcpy(&credentials, frame.data, sizeof(credentials));
        credentials.ssid[sizeof(credentials.ssid) - 1] = '\0';
        credentials.password[sizeof(credentials.password) - 1] = '\0';
        ESP_LOGI(kLogTag, "robot sent Wi-Fi '%s'", credentials.ssid);
        const esp_err_t error = wifi_.Connect(credentials.ssid, credentials.password);
        memset(&credentials, 0, sizeof(credentials));
        if (error != ESP_OK) ESP_LOGW(kLogTag, "connect: %s", esp_err_to_name(error));
    }
    SendStatus();
}

void MasterLink::SendHello() {
    camlink::Hello hello = {};
    memcpy(hello.challenge, challenge_, camlink::kChallengeLength);
    camlink::Seal(&hello, sizeof(hello), MessageType::Hello, key_, own_mac_);
    esp_now_send(camlink::kBroadcast, reinterpret_cast<const uint8_t*>(&hello), sizeof(hello));
}

void MasterLink::SendStatus() {
    if (!have_master_) return;
    const CameraWifiStatus wifi = wifi_.status();
    camlink::Status report = {};
    report.state = static_cast<uint8_t>(wifi.state);
    report.rssi = wifi.rssi;
    wifi_ap_record_t ap = {};
    if (wifi.state == CameraWifiState::Connected && esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
        report.rssi = ap.rssi;
    }
    strlcpy(report.ssid, wifi.ssid, sizeof(report.ssid));
    strlcpy(report.ip, wifi.ip, sizeof(report.ip));
    memcpy(report.challenge, challenge_, camlink::kChallengeLength);
    camlink::Seal(&report, sizeof(report), MessageType::Status, key_, own_mac_);
    // Encrypted: the robot is registered with the pairing key as its LMK.
    esp_now_send(master_mac_, reinterpret_cast<const uint8_t*>(&report), sizeof(report));
}

void MasterLink::NewChallenge() { esp_fill_random(challenge_, sizeof(challenge_)); }

void MasterLink::SetLed(bool on) {
    if (kLedGpio < 0) return;
    gpio_set_level(static_cast<gpio_num_t>(kLedGpio), on ? kLedOnLevel : !kLedOnLevel);
}

}  // namespace sesame
