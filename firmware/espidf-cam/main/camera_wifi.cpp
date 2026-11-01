#include "camera_wifi.hpp"

#include "diagnostics.hpp"

#include <cstring>

extern "C" {
#include "esp_check.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_timer.h"
#include "esp_netif.h"
#include "esp_wifi.h"
#include "nvs_flash.h"
}

namespace sesame {
namespace {

using camlink::CameraWifiState;

constexpr char kLogTag[] = "sesame_cam_wifi";
// Same policy as the robot: a new network fails after this many attempts, a
// network that worked before is retried forever.
constexpr uint8_t kMaxNewNetworkAttempts = 3;
constexpr uint64_t kRetryDelayUs = 5 * 1000 * 1000;
// Mesh and multi-radio routers give several access points one SSID, often
// on the same channel. The driver's default joins the first one it hears,
// which here was a -60 dBm node in 5 of 6 boots instead of the -49 dBm one
// next to it: a few fps, stalls and drops. Scan everything, take the
// strongest, and when the signal later falls below kRoamRssi (the robot
// moved), look for an access point at least kRoamMarginDb stronger.
constexpr int8_t kRoamRssi = -67;
constexpr int kRoamMarginDb = 8;
constexpr int64_t kRoamScanIntervalUs = 30 * 1000 * 1000;

void PreferStrongestAp(wifi_config_t& config) {
    config.sta.scan_method = WIFI_ALL_CHANNEL_SCAN;
    config.sta.sort_method = WIFI_CONNECT_AP_BY_SIGNAL;
    config.sta.bssid_set = false;
}

}  // namespace

esp_err_t CameraWifi::Start() {
    esp_err_t error = nvs_flash_init();
    if (error == ESP_ERR_NVS_NO_FREE_PAGES || error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_RETURN_ON_ERROR(nvs_flash_erase(), kLogTag, "erase incompatible NVS");
        error = nvs_flash_init();
    }
    ESP_RETURN_ON_ERROR(error, kLogTag, "initialize NVS");
    ESP_RETURN_ON_ERROR(esp_netif_init(), kLogTag, "initialize network interface");
    ESP_RETURN_ON_ERROR(esp_event_loop_create_default(), kLogTag, "create event loop");
    esp_netif_t* netif = esp_netif_create_default_wifi_sta();
    if (netif == nullptr) return ESP_FAIL;
    esp_netif_set_hostname(netif, "sesame-cam");

    wifi_init_config_t init_config = WIFI_INIT_CONFIG_DEFAULT();
    ESP_RETURN_ON_ERROR(esp_wifi_init(&init_config), kLogTag, "initialize Wi-Fi");
    ESP_RETURN_ON_ERROR(esp_wifi_set_storage(WIFI_STORAGE_FLASH), kLogTag, "set storage");
    ESP_RETURN_ON_ERROR(esp_event_handler_instance_register(WIFI_EVENT, ESP_EVENT_ANY_ID,
                                                            OnEvent, this, nullptr),
                        kLogTag, "register Wi-Fi events");
    ESP_RETURN_ON_ERROR(esp_event_handler_instance_register(IP_EVENT, IP_EVENT_STA_GOT_IP,
                                                            OnEvent, this, nullptr),
                        kLogTag, "register IP events");
    const esp_timer_create_args_t timer_args = {
        .callback = OnRetryTimer,
        .arg = this,
        .dispatch_method = ESP_TIMER_TASK,
        .name = "wifi_retry",
        .skip_unhandled_events = true,
    };
    ESP_RETURN_ON_ERROR(esp_timer_create(&timer_args, &retry_timer_), kLogTag, "retry timer");

    wifi_config_t stored = {};
    esp_wifi_get_config(WIFI_IF_STA, &stored);
    if (stored.sta.ssid[0] != '\0') {
        // Networks saved by older firmware joined the first access point.
        PreferStrongestAp(stored);
        esp_wifi_set_config(WIFI_IF_STA, &stored);
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        strlcpy(status_.ssid, reinterpret_cast<const char*>(stored.sta.ssid),
                sizeof(status_.ssid));
        status_.state =
            status_.ssid[0] ? CameraWifiState::Connecting : CameraWifiState::Unconfigured;
        ever_connected_ = status_.ssid[0] != '\0';
    }
    ESP_RETURN_ON_ERROR(esp_wifi_set_mode(WIFI_MODE_STA), kLogTag, "set station mode");
    ESP_RETURN_ON_ERROR(esp_wifi_start(), kLogTag, "start Wi-Fi");
    // No BLE here, so the radio can stay awake: steadier video and no lost
    // ESP-NOW frames.
    esp_wifi_set_ps(WIFI_PS_NONE);
    ESP_LOGI(kLogTag, "Wi-Fi station started (%s)",
             status_.ssid[0] ? status_.ssid : "waiting for the robot");
    return ESP_OK;
}

esp_err_t CameraWifi::Connect(const char* ssid, const char* password) {
    const size_t ssid_length = strlen(ssid);
    const size_t password_length = strlen(password);
    if (ssid_length == 0 || ssid_length > 32 || password_length > 64) return ESP_ERR_INVALID_ARG;
    wifi_config_t config = {};
    memcpy(config.sta.ssid, ssid, ssid_length);
    memcpy(config.sta.password, password, password_length);
    config.sta.threshold.authmode = password_length ? WIFI_AUTH_WPA_PSK : WIFI_AUTH_OPEN;
    config.sta.pmf_cfg.capable = true;
    PreferStrongestAp(config);

    esp_timer_stop(retry_timer_);
    {
        std::lock_guard<std::mutex> lock(mutex_);
        strlcpy(status_.ssid, ssid, sizeof(status_.ssid));
        status_.state = CameraWifiState::Connecting;
        status_.ip[0] = '\0';
        status_.channel = 0;
        status_.rssi = 0;
        attempts_ = 0;
        ever_connected_ = false;
        suspended_ = false;
    }
    esp_wifi_disconnect();
    const esp_err_t error = esp_wifi_set_config(WIFI_IF_STA, &config);
    memset(&config, 0, sizeof(config));
    ESP_RETURN_ON_ERROR(error, kLogTag, "store network");
    ESP_LOGI(kLogTag, "connecting to '%s'", ssid);
    return esp_wifi_connect();
}

esp_err_t CameraWifi::Forget() {
    esp_timer_stop(retry_timer_);
    {
        std::lock_guard<std::mutex> lock(mutex_);
        status_ = {};
        ever_connected_ = false;
        suspended_ = false;
    }
    esp_wifi_disconnect();
    wifi_config_t empty = {};
    ESP_RETURN_ON_ERROR(esp_wifi_set_config(WIFI_IF_STA, &empty), kLogTag, "clear network");
    ESP_LOGI(kLogTag, "stored network forgotten");
    return ESP_OK;
}

esp_err_t CameraWifi::Suspend() {
    esp_timer_stop(retry_timer_);
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (suspended_ || status_.ssid[0] == '\0') return ESP_OK;
        suspended_ = true;
        status_.state = CameraWifiState::Failed;
        status_.ip[0] = '\0';
        status_.channel = 0;
        status_.rssi = 0;
        ++g_diagnostics.wifi_suspends;
        ESP_LOGW(kLogTag, "robot not heard at boot; leaving '%s' to look for it", status_.ssid);
    }
    return esp_wifi_disconnect();
}

esp_err_t CameraWifi::Resume() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!suspended_) return ESP_OK;
        suspended_ = false;
        status_.state = CameraWifiState::Connecting;
        ESP_LOGI(kLogTag, "robot not found; rejoining '%s'", status_.ssid);
    }
    return esp_wifi_connect();
}

CameraWifiStatus CameraWifi::status() const {
    CameraWifiStatus status;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        status = status_;
    }
    // Live signal, not the value at connection time.
    wifi_ap_record_t ap = {};
    if (status.state == CameraWifiState::Connected && esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
        status.rssi = ap.rssi;
    }
    return status;
}

void CameraWifi::OnSignalLow() {
    const int64_t now = esp_timer_get_time();
    if (roam_scanning_ || roaming_ || now - last_roam_scan_us_ < kRoamScanIntervalUs) {
        esp_wifi_set_rssi_threshold(kRoamRssi);  // re-arm; the event fires once
        return;
    }
    wifi_scan_config_t scan = {};
    CameraWifiStatus current = status();
    scan.ssid = reinterpret_cast<uint8_t*>(current.ssid);
    if (esp_wifi_scan_start(&scan, false) == ESP_OK) {
        roam_scanning_ = true;
        last_roam_scan_us_ = now;
        ESP_LOGI(kLogTag, "signal %d dBm; looking for a stronger access point", current.rssi);
    }
}

void CameraWifi::OnScanDone() {
    if (!roam_scanning_) return;  // someone else's scan
    roam_scanning_ = false;
    wifi_ap_record_t ap = {};
    const bool connected = esp_wifi_sta_get_ap_info(&ap) == ESP_OK;
    uint16_t count = 8;
    wifi_ap_record_t records[8];
    if (esp_wifi_scan_get_ap_records(&count, records) != ESP_OK) count = 0;
    const wifi_ap_record_t* best = nullptr;
    for (uint16_t i = 0; i < count; ++i) {
        if (connected && memcmp(records[i].bssid, ap.bssid, sizeof(ap.bssid)) == 0) continue;
        if (best == nullptr || records[i].rssi > best->rssi) best = &records[i];
    }
    if (connected && best != nullptr && best->rssi >= ap.rssi + kRoamMarginDb) {
        ESP_LOGI(kLogTag, "roaming from %d dBm to " MACSTR " at %d dBm", ap.rssi,
                 MAC2STR(best->bssid), best->rssi);
        ++g_diagnostics.roams;
        roaming_ = true;
        // Reconnecting scans again and joins the strongest (PreferStrongestAp).
        esp_wifi_disconnect();
        return;
    }
    esp_wifi_set_rssi_threshold(kRoamRssi);
}

void CameraWifi::OnEvent(void* context, esp_event_base_t base, int32_t id, void* data) {
    static_cast<CameraWifi*>(context)->HandleEvent(base, id, data);
}

void CameraWifi::OnRetryTimer(void* context) { static_cast<CameraWifi*>(context)->Retry(); }

void CameraWifi::Retry() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (suspended_) return;
    }
    esp_wifi_connect();
}

void CameraWifi::HandleEvent(esp_event_base_t base, int32_t id, void* data) {
    if (base == WIFI_EVENT && id == WIFI_EVENT_STA_START) {
        if (status().ssid[0] != '\0') esp_wifi_connect();
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_BSS_RSSI_LOW) {
        OnSignalLow();
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_SCAN_DONE) {
        OnScanDone();
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
        const auto* event = static_cast<const wifi_event_sta_disconnected_t*>(data);
        std::lock_guard<std::mutex> lock(mutex_);
        // Forget() or Suspend() disconnected on purpose.
        if (status_.ssid[0] == '\0' || suspended_) return;
        status_.ip[0] = '\0';
        status_.channel = 0;
        status_.rssi = 0;
        status_.bssid[0] = '\0';
        if (roaming_) {
            // Left on purpose for a stronger access point: rejoin at once.
            roaming_ = false;
            status_.state = CameraWifiState::Connecting;
            esp_wifi_connect();
            return;
        }
        ++attempts_;
        ++g_diagnostics.wifi_drops;
        g_diagnostics.last_drop_reason = event->reason;
        ESP_LOGW(kLogTag, "disconnected (reason %u, attempt %u)", event->reason, attempts_);
        if (ever_connected_) {
            status_.state = CameraWifiState::Connecting;
            esp_timer_start_once(retry_timer_, kRetryDelayUs);
        } else if (attempts_ >= kMaxNewNetworkAttempts) {
            // Wait for the robot to push working credentials.
            status_.state = CameraWifiState::Failed;
        } else {
            status_.state = CameraWifiState::Connecting;
            esp_wifi_connect();
        }
    } else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
        const auto* event = static_cast<const ip_event_got_ip_t*>(data);
        wifi_ap_record_t ap = {};
        const bool have_ap = esp_wifi_sta_get_ap_info(&ap) == ESP_OK;
        std::lock_guard<std::mutex> lock(mutex_);
        if (suspended_) return;  // joined just before Suspend() disconnected
        snprintf(status_.ip, sizeof(status_.ip), IPSTR, IP2STR(&event->ip_info.ip));
        status_.rssi = have_ap ? ap.rssi : 0;
        status_.channel = have_ap ? ap.primary : 0;
        if (have_ap) snprintf(status_.bssid, sizeof(status_.bssid), MACSTR, MAC2STR(ap.bssid));
        status_.state = CameraWifiState::Connected;
        attempts_ = 0;
        ever_connected_ = true;
        ESP_LOGI(kLogTag, "connected to %s (%d dBm, channel %u), IP %s", status_.bssid,
                 status_.rssi, status_.channel, status_.ip);
        esp_wifi_set_rssi_threshold(kRoamRssi);
    }
}

}  // namespace sesame
