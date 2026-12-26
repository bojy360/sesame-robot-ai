#include "wifi_manager.hpp"

#include <algorithm>
#include <cstring>

extern "C" {
#include "esp_check.h"
#include "esp_log.h"
#include "esp_netif.h"
#include "esp_sntp.h"
#include "esp_wifi.h"
#include "nvs_flash.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_wifi";
// A new network is reported as failed after this many attempts (bad password,
// wrong band, out of range). A network that worked before is retried forever.
constexpr uint8_t kMaxNewNetworkAttempts = 3;
constexpr uint64_t kRetryDelayUs = 10 * 1000 * 1000;

}  // namespace

const char* WifiStateName(WifiState state) {
    switch (state) {
        case WifiState::Unconfigured: return "unconfigured";
        case WifiState::Connecting: return "connecting";
        case WifiState::Connected: return "connected";
        case WifiState::Disconnected: return "disconnected";
        case WifiState::Failed: return "failed";
    }
    return "unknown";
}

esp_err_t WifiManager::Start() {
    esp_err_t error = nvs_flash_init();
    if (error == ESP_ERR_NVS_NO_FREE_PAGES || error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_RETURN_ON_ERROR(nvs_flash_erase(), kLogTag, "erase incompatible NVS");
        error = nvs_flash_init();
    }
    ESP_RETURN_ON_ERROR(error, kLogTag, "initialize NVS");
    ESP_RETURN_ON_ERROR(esp_netif_init(), kLogTag, "initialize network interface");
    error = esp_event_loop_create_default();
    if (error != ESP_OK && error != ESP_ERR_INVALID_STATE) return error;
    if (esp_netif_create_default_wifi_sta() == nullptr) return ESP_FAIL;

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
    if (stored.sta.ssid[0] != '\0' &&
        (stored.sta.scan_method != WIFI_ALL_CHANNEL_SCAN ||
         stored.sta.sort_method != WIFI_CONNECT_AP_BY_SIGNAL)) {
        // Always pick the strongest AP (important on multi-AP/mesh networks).
        stored.sta.scan_method = WIFI_ALL_CHANNEL_SCAN;
        stored.sta.sort_method = WIFI_CONNECT_AP_BY_SIGNAL;
        esp_wifi_set_config(WIFI_IF_STA, &stored);
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        strlcpy(status_.ssid, reinterpret_cast<const char*>(stored.sta.ssid),
                sizeof(status_.ssid));
        status_.state = status_.ssid[0] ? WifiState::Connecting : WifiState::Unconfigured;
        // Stored credentials have worked before; keep retrying them.
        ever_connected_ = status_.ssid[0] != '\0';
    }
    ESP_RETURN_ON_ERROR(esp_wifi_set_mode(WIFI_MODE_STA), kLogTag, "set station mode");
    ESP_RETURN_ON_ERROR(esp_wifi_start(), kLogTag, "start Wi-Fi");
    ESP_LOGI(kLogTag, "Wi-Fi station started (%s)",
             status_.ssid[0] ? status_.ssid : "not provisioned");
    return ESP_OK;
}

esp_err_t WifiManager::Connect(const char* ssid, const char* password) {
    if (ssid == nullptr || ssid[0] == '\0' || strlen(ssid) > 32) return ESP_ERR_INVALID_ARG;
    if (password == nullptr) password = "";
    const size_t password_length = strlen(password);
    // WPA2 passphrases are 8-63 characters (64 means a hex PSK); empty is open.
    if (password_length > 64 || (password_length > 0 && password_length < 8)) {
        return ESP_ERR_INVALID_ARG;
    }
    wifi_config_t config = {};
    memcpy(config.sta.ssid, ssid, strlen(ssid));
    memcpy(config.sta.password, password, password_length);
    config.sta.threshold.authmode = password_length ? WIFI_AUTH_WPA_PSK : WIFI_AUTH_OPEN;
    config.sta.pmf_cfg.capable = true;
    config.sta.scan_method = WIFI_ALL_CHANNEL_SCAN;
    config.sta.sort_method = WIFI_CONNECT_AP_BY_SIGNAL;

    esp_timer_stop(retry_timer_);
    {
        std::lock_guard<std::mutex> lock(mutex_);
        strlcpy(status_.ssid, ssid, sizeof(status_.ssid));
        status_.ip[0] = '\0';
        attempts_ = 0;
        ever_connected_ = false;
    }
    esp_wifi_disconnect();
    ESP_RETURN_ON_ERROR(esp_wifi_set_config(WIFI_IF_STA, &config), kLogTag, "store network");
    Update(WifiState::Connecting, 0);
    ESP_LOGI(kLogTag, "connecting to '%s'", ssid);
    return esp_wifi_connect();
}

esp_err_t WifiManager::Forget() {
    esp_timer_stop(retry_timer_);
    {
        std::lock_guard<std::mutex> lock(mutex_);
        status_.ssid[0] = '\0';
        status_.ip[0] = '\0';
        ever_connected_ = false;
    }
    esp_wifi_disconnect();
    wifi_config_t empty = {};
    ESP_RETURN_ON_ERROR(esp_wifi_set_config(WIFI_IF_STA, &empty), kLogTag, "clear network");
    Update(WifiState::Unconfigured, 0);
    ESP_LOGI(kLogTag, "stored network forgotten");
    return ESP_OK;
}

esp_err_t WifiManager::StartScan() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (scanning_) return ESP_OK;
        scanning_ = true;
    }
    wifi_scan_config_t config = {};
    config.show_hidden = false;
    const esp_err_t error = esp_wifi_scan_start(&config, false);
    if (error != ESP_OK) {
        std::lock_guard<std::mutex> lock(mutex_);
        scanning_ = false;
    }
    return error;
}

WifiStatus WifiManager::status() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return status_;
}

void WifiManager::OnEvent(void* context, esp_event_base_t base, int32_t id, void* data) {
    static_cast<WifiManager*>(context)->HandleEvent(base, id, data);
}

void WifiManager::OnRetryTimer(void*) {
    esp_wifi_connect();
}

void WifiManager::Update(WifiState state, uint8_t reason) {
    WifiStatus snapshot;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        status_.state = state;
        status_.reason = reason;
        if (state != WifiState::Connected) {
            status_.ip[0] = '\0';
            status_.rssi = 0;
        }
        snapshot = status_;
    }
    if (listener_ != nullptr) listener_->OnWifiStatus(snapshot);
}

void WifiManager::HandleEvent(esp_event_base_t base, int32_t id, void* data) {
    if (base == WIFI_EVENT && id == WIFI_EVENT_STA_START) {
        if (status().ssid[0] != '\0') esp_wifi_connect();
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
        const auto* event = static_cast<const wifi_event_sta_disconnected_t*>(data);
        bool configured;
        bool retry_forever;
        uint8_t attempts;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            configured = status_.ssid[0] != '\0';
            retry_forever = ever_connected_;
            attempts = ++attempts_;
        }
        if (!configured) return;  // Forget() disconnected on purpose
        ESP_LOGW(kLogTag, "disconnected (reason %u, attempt %u)", event->reason, attempts);
        if (!retry_forever && attempts >= kMaxNewNetworkAttempts) {
            Update(WifiState::Failed, event->reason);
        } else if (!retry_forever) {
            Update(WifiState::Connecting, event->reason);
            esp_wifi_connect();
        } else {
            Update(WifiState::Disconnected, event->reason);
            esp_timer_start_once(retry_timer_, kRetryDelayUs);
        }
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_SCAN_DONE) {
        DeliverScan();
    } else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
        const auto* event = static_cast<const ip_event_got_ip_t*>(data);
        wifi_ap_record_t ap = {};
        const bool have_ap = esp_wifi_sta_get_ap_info(&ap) == ESP_OK;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            snprintf(status_.ip, sizeof(status_.ip), IPSTR, IP2STR(&event->ip_info.ip));
            status_.rssi = have_ap ? ap.rssi : 0;
            attempts_ = 0;
            ever_connected_ = true;
        }
        ESP_LOGI(kLogTag, "connected, IP " IPSTR, IP2STR(&event->ip_info.ip));
        if (!esp_sntp_enabled()) {
            esp_sntp_setoperatingmode(ESP_SNTP_OPMODE_POLL);
            esp_sntp_setservername(0, "ntp.aliyun.com");
            esp_sntp_setservername(1, "pool.ntp.org");
            esp_sntp_init();
            ESP_LOGI(kLogTag, "SNTP started for clock sync");
        }
        WifiStatus snapshot;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            status_.state = WifiState::Connected;
            status_.reason = 0;
            snapshot = status_;
        }
        if (listener_ != nullptr) listener_->OnWifiStatus(snapshot);
    }
}

void WifiManager::DeliverScan() {
    uint16_t count = 0;
    esp_wifi_scan_get_ap_num(&count);
    static wifi_ap_record_t records[32];
    uint16_t fetched = std::min<uint16_t>(count, 32);
    if (esp_wifi_scan_get_ap_records(&fetched, records) != ESP_OK) fetched = 0;
    // Strongest entry per SSID, strongest first; hidden networks are skipped.
    static WifiAccessPoint points[kMaxScanResults];
    size_t found = 0;
    std::sort(records, records + fetched,
              [](const wifi_ap_record_t& a, const wifi_ap_record_t& b) { return a.rssi > b.rssi; });
    for (uint16_t i = 0; i < fetched && found < kMaxScanResults; ++i) {
        const char* ssid = reinterpret_cast<const char*>(records[i].ssid);
        if (ssid[0] == '\0') continue;
        bool duplicate = false;
        for (size_t j = 0; j < found && !duplicate; ++j) duplicate = strcmp(points[j].ssid, ssid) == 0;
        if (duplicate) continue;
        strlcpy(points[found].ssid, ssid, sizeof(points[found].ssid));
        points[found].rssi = records[i].rssi;
        points[found].secure = records[i].authmode != WIFI_AUTH_OPEN;
        ++found;
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        scanning_ = false;
    }
    if (listener_ != nullptr) listener_->OnWifiScanDone(points, found);
}

}  // namespace sesame
