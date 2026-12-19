#include "camera_link.hpp"

#include <cstring>

extern "C" {
#include "esp_check.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_timer.h"
#include "esp_wifi.h"
#include "freertos/task.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_camlink";
// The camera reports every 2 s; BLE coexistence puts our radio to sleep
// between beacons, so allow several lost reports before calling it offline.
constexpr int64_t kOfflineTimeoutUs = 10 * 1000 * 1000;
constexpr int64_t kPushIntervalUs = 10 * 1000 * 1000;
// A camera that worked before retries its stored network forever; if it is
// still not connected after this long, the router's password probably changed.
constexpr int64_t kStuckConnectingUs = 30 * 1000 * 1000;

CameraLink* g_link = nullptr;

template <size_t N>
void CopyField(char (&output)[N], const char* input, size_t input_size) {
    const size_t length = strnlen(input, input_size < N ? input_size : N - 1);
    memcpy(output, input, length);
    output[length] = '\0';
}

}  // namespace

esp_err_t CameraLink::Start() {
    if (!camlink::LoadKey(key_)) {
        ESP_LOGE(kLogTag,
                 "CONFIG_SESAME_CAMLINK_KEY must be 32 hex characters (idf.py menuconfig); "
                 "camera link disabled");
        return ESP_ERR_INVALID_ARG;
    }
    ESP_RETURN_ON_ERROR(esp_wifi_get_mac(WIFI_IF_STA, own_mac_), kLogTag, "read MAC");
    frames_ = xQueueCreate(8, sizeof(Frame));
    ESP_RETURN_ON_FALSE(frames_ != nullptr, ESP_ERR_NO_MEM, kLogTag, "create queue");
    g_link = this;
    ESP_RETURN_ON_ERROR(esp_now_init(), kLogTag, "initialize ESP-NOW");
    ESP_RETURN_ON_ERROR(esp_now_set_pmk(key_), kLogTag, "set PMK");
    ESP_RETURN_ON_ERROR(esp_now_register_recv_cb(OnReceive), kLogTag, "register receiver");
    ESP_RETURN_ON_ERROR(camlink::AddPeer(camlink::kBroadcast, nullptr), kLogTag,
                        "add broadcast peer");
    ESP_RETURN_ON_FALSE(xTaskCreate(Task, "camera_link", 4096, this, 5, nullptr) == pdPASS,
                        ESP_ERR_NO_MEM, kLogTag, "create task");
    ESP_LOGI(kLogTag, "waiting for the ESP32-CAM camera module");
    return ESP_OK;
}

CameraLinkStatus CameraLink::status() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return status_;
}

void CameraLink::SetListener(Listener listener, void* context) {
    std::lock_guard<std::mutex> lock(mutex_);
    listener_ = listener;
    listener_context_ = context;
}

void CameraLink::OnReceive(const esp_now_recv_info_t* info, const uint8_t* data, int size) {
    // Runs in the Wi-Fi task: copy and hand off, never send from here.
    if (g_link == nullptr || size <= 0 || size > static_cast<int>(sizeof(Frame::data))) return;
    Frame frame;
    memcpy(frame.sender, info->src_addr, camlink::kMacLength);
    frame.size = static_cast<uint8_t>(size);
    memcpy(frame.data, data, size);
    xQueueSend(g_link->frames_, &frame, 0);
}

esp_err_t CameraLink::GrantOta(const uint8_t token[camlink::kOtaTokenLength]) {
    if (frames_ == nullptr) return ESP_ERR_INVALID_STATE;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!status_.online) return ESP_ERR_INVALID_STATE;
        memcpy(ota_token_, token, sizeof(ota_token_));
        ota_pending_ = true;
    }
    // An empty frame only wakes the link task.
    Frame wake = {};
    xQueueSend(frames_, &wake, 0);
    return ESP_OK;
}

void CameraLink::SendOtaGrant() {
    camlink::OtaGrant grant = {};
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!ota_pending_) return;
        ota_pending_ = false;
        memcpy(grant.token, ota_token_, sizeof(grant.token));
        memset(ota_token_, 0, sizeof(ota_token_));
    }
    if (!have_camera_) return;
    memcpy(grant.challenge, challenge_, camlink::kChallengeLength);
    camlink::Seal(&grant, sizeof(grant), camlink::MessageType::OtaGrant, key_, own_mac_);
    // Encrypted: the camera is registered with the pairing key as its LMK.
    const esp_err_t error =
        esp_now_send(camera_mac_, reinterpret_cast<const uint8_t*>(&grant), sizeof(grant));
    memset(&grant, 0, sizeof(grant));
    ESP_LOGI(kLogTag, "allowed one camera firmware update: %s", esp_err_to_name(error));
}

void CameraLink::Task(void* context) { static_cast<CameraLink*>(context)->Run(); }

void CameraLink::Run() {
    while (true) {
        Frame frame;
        if (xQueueReceive(frames_, &frame, pdMS_TO_TICKS(500)) == pdTRUE) Handle(frame);
        SendOtaGrant();
        bool went_offline = false;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (status_.online && esp_timer_get_time() - last_status_us_ > kOfflineTimeoutUs) {
                status_.online = false;
                status_.ip[0] = '\0';
                went_offline = true;
            }
        }
        if (went_offline) {
            ESP_LOGW(kLogTag, "camera module offline");
            Notify();
        }
        Sync();
    }
}

void CameraLink::Handle(const Frame& frame) {
    camlink::MessageType type;
    if (!camlink::Open(frame.data, frame.size, key_, frame.sender, &type)) return;
    if (type == camlink::MessageType::Hello) {
        HandleHello(frame);
    } else if (type == camlink::MessageType::Status) {
        HandleStatus(frame);
    }
}

void CameraLink::HandleHello(const Frame& frame) {
    const auto* hello = reinterpret_cast<const camlink::Hello*>(frame.data);
    if (!have_camera_ || memcmp(camera_mac_, frame.sender, camlink::kMacLength) != 0) {
        if (have_camera_) esp_now_del_peer(camera_mac_);
        if (camlink::AddPeer(frame.sender, key_) != ESP_OK) {
            ESP_LOGW(kLogTag, "cannot register camera peer");
            return;
        }
        memcpy(camera_mac_, frame.sender, camlink::kMacLength);
        have_camera_ = true;
        ESP_LOGI(kLogTag, "camera module " MACSTR " paired", MAC2STR(camera_mac_));
    }
    // Broadcast: the camera cannot decrypt our unicast until it knows our MAC.
    camlink::HelloAck ack = {};
    memcpy(ack.camera, frame.sender, camlink::kMacLength);
    memcpy(ack.challenge, hello->challenge, camlink::kChallengeLength);
    camlink::Seal(&ack, sizeof(ack), camlink::MessageType::HelloAck, key_, own_mac_);
    esp_now_send(camlink::kBroadcast, reinterpret_cast<const uint8_t*>(&ack), sizeof(ack));
}

void CameraLink::HandleStatus(const Frame& frame) {
    if (!have_camera_ || memcmp(camera_mac_, frame.sender, camlink::kMacLength) != 0) return;
    const auto* report = reinterpret_cast<const camlink::Status*>(frame.data);
    const auto state = static_cast<camlink::CameraWifiState>(report->state);
    const int64_t now = esp_timer_get_time();
    memcpy(challenge_, report->challenge, camlink::kChallengeLength);
    last_status_us_ = now;
    if (state != camlink::CameraWifiState::Connecting) {
        connecting_since_us_ = 0;
    } else if (connecting_since_us_ == 0) {
        connecting_since_us_ = now;
    }
    bool changed;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        char ip[sizeof(status_.ip)] = {};
        if (state == camlink::CameraWifiState::Connected) {
            CopyField(ip, report->ip, sizeof(report->ip));
        }
        changed = !status_.online || status_.state != state || strcmp(ip, status_.ip) != 0;
        status_.online = true;
        status_.state = state;
        status_.rssi = report->rssi;
        CopyField(status_.ssid, report->ssid, sizeof(report->ssid));
        strlcpy(status_.ip, ip, sizeof(status_.ip));
    }
    if (changed) {
        const CameraLinkStatus snapshot = status();
        ESP_LOGI(kLogTag, "camera module %s%s%s", camlink::CameraWifiStateName(snapshot.state),
                 snapshot.ip[0] ? ", IP " : "", snapshot.ip);
        Notify();
    }
    Sync();
}

void CameraLink::Sync() {
    const CameraLinkStatus camera = status();
    const int64_t now = esp_timer_get_time();
    if (!camera.online || now - last_push_us_ < kPushIntervalUs) return;

    wifi_config_t config = {};
    if (esp_wifi_get_config(WIFI_IF_STA, &config) != ESP_OK) return;
    char ssid[33] = {};
    CopyField(ssid, reinterpret_cast<const char*>(config.sta.ssid), sizeof(config.sta.ssid));

    if (ssid[0] == '\0') {
        // The robot forgot its network (App `wifi.forget`); so does the camera.
        if (camera.state == camlink::CameraWifiState::Unconfigured) return;
        camlink::Forget forget = {};
        memcpy(forget.challenge, challenge_, camlink::kChallengeLength);
        camlink::Seal(&forget, sizeof(forget), camlink::MessageType::Forget, key_, own_mac_);
        esp_now_send(camera_mac_, reinterpret_cast<const uint8_t*>(&forget), sizeof(forget));
        last_push_us_ = now;
        ESP_LOGI(kLogTag, "asked the camera module to forget its network");
        return;
    }
    // Only share credentials the robot itself has joined successfully.
    if (wifi_.status().state != WifiState::Connected) return;
    const bool same_network = strcmp(camera.ssid, ssid) == 0;
    if (same_network && camera.state == camlink::CameraWifiState::Connected) return;
    if (same_network && camera.state == camlink::CameraWifiState::Connecting &&
        now - connecting_since_us_ < kStuckConnectingUs) {
        return;
    }

    camlink::Credentials credentials = {};
    strlcpy(credentials.ssid, ssid, sizeof(credentials.ssid));
    CopyField(credentials.password, reinterpret_cast<const char*>(config.sta.password),
              sizeof(config.sta.password));
    memcpy(credentials.challenge, challenge_, camlink::kChallengeLength);
    camlink::Seal(&credentials, sizeof(credentials), camlink::MessageType::Credentials, key_,
                  own_mac_);
    // Encrypted: the camera is registered with the pairing key as its LMK.
    const esp_err_t error = esp_now_send(
        camera_mac_, reinterpret_cast<const uint8_t*>(&credentials), sizeof(credentials));
    memset(&credentials, 0, sizeof(credentials));
    memset(&config, 0, sizeof(config));
    last_push_us_ = now;
    ESP_LOGI(kLogTag, "sent Wi-Fi '%s' to the camera module: %s", ssid, esp_err_to_name(error));
}

void CameraLink::Notify() {
    Listener listener;
    void* context;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        listener = listener_;
        context = listener_context_;
    }
    if (listener != nullptr) listener(context);
}

}  // namespace sesame
