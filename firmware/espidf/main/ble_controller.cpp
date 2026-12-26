#include "ble_controller.hpp"

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>

#include "clock_face.hpp"
#include "json_fields.hpp"

extern "C" {
#include "esp_app_desc.h"
#include "esp_check.h"
#include "esp_log.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "host/ble_att.h"
#include "host/ble_gap.h"
#include "host/ble_gatt.h"
#include "host/ble_hs.h"
#include "host/ble_hs_mbuf.h"
#include "host/ble_store.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
// NimBLE's persistent bond store (NVS when CONFIG_BT_NIMBLE_NVS_PERSIST=y).
void ble_store_config_init(void);
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_ble";
// Requests larger than this are rejected; clients must negotiate an ATT MTU of
// at least 185 so that requests and responses fit in a single PDU.
constexpr size_t kMaxRequestLength = 180;
constexpr size_t kMaxResponseLength = 180;
// Wi-Fi requests carry an SSID and a passphrase; clients may use long writes.
constexpr size_t kMaxWifiRequestLength = 256;
constexpr size_t kMaxWifiMessageLength = 320;
// How long `notice.show` keeps a notice on screen.
constexpr uint32_t kDefaultNoticeMs = 10000;
constexpr uint32_t kMinNoticeMs = 1000;
constexpr uint32_t kMaxNoticeMs = 60000;

BleController* g_controller = nullptr;
char g_device_name[16] = "Sesame";
uint8_t g_own_address_type = BLE_OWN_ADDR_PUBLIC;
// Written by the NimBLE host task, read by the joint timer task.
std::atomic<uint16_t> g_conn_handle{BLE_HS_CONN_HANDLE_NONE};
uint16_t g_event_handle = 0;
std::atomic<bool> g_event_subscribed{false};
std::atomic<bool> g_force_joints{false};
std::atomic<bool> g_force_battery{false};
uint16_t g_wifi_event_handle = 0;
std::atomic<bool> g_wifi_subscribed{false};
esp_timer_handle_t g_joint_timer = nullptr;
// Motion frames are 100 ms with 20 ms servo staggering; 50 ms keeps the App
// model in step without flooding the link.
constexpr uint64_t kJointPeriodUs = 50 * 1000;

// UUID base d9f8b3f0-2c1a-4d4e-9a40-17c3e531xxxx, stored little-endian.
#define SESAME_UUID(short_id)                                                         \
    BLE_UUID128_INIT(static_cast<uint8_t>((short_id) & 0xff),                         \
                     static_cast<uint8_t>((short_id) >> 8), 0x31, 0xe5, 0xc3, 0x17,   \
                     0x40, 0x9a, 0x4e, 0x4d, 0x1a, 0x2c, 0xf0, 0xb3, 0xf8, 0xd9)

const ble_uuid128_t kServiceUuid = SESAME_UUID(0x0001);
const ble_uuid128_t kCommandUuid = SESAME_UUID(0x0002);
const ble_uuid128_t kEventUuid = SESAME_UUID(0x0003);
const ble_uuid128_t kInfoUuid = SESAME_UUID(0x0004);
const ble_uuid128_t kOtaDataUuid = SESAME_UUID(0x0005);
const ble_uuid128_t kWifiServiceUuid = SESAME_UUID(0x0010);
const ble_uuid128_t kWifiRequestUuid = SESAME_UUID(0x0011);
const ble_uuid128_t kWifiEventUuid = SESAME_UUID(0x0012);

ble_gatt_chr_def g_characteristics[5];
ble_gatt_chr_def g_wifi_characteristics[3];
ble_gatt_svc_def g_services[3];

int AppendText(os_mbuf* buffer, const char* text) {
    return os_mbuf_append(buffer, text, strlen(text)) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
}

void NotifyOn(uint16_t attribute, bool subscribed, const char* json) {
    const uint16_t connection = g_conn_handle;
    if (connection == BLE_HS_CONN_HANDLE_NONE || !subscribed) return;
    const size_t length = strlen(json);
    // A truncated notification would be invalid JSON; drop it instead.
    if (length + 3 > ble_att_mtu(connection)) {
        ESP_LOGW(kLogTag, "notification of %u bytes exceeds the MTU", static_cast<unsigned>(length));
        return;
    }
    os_mbuf* buffer = ble_hs_mbuf_from_flat(json, length);
    if (buffer == nullptr) return;
    const int result = ble_gatts_notify_custom(connection, attribute, buffer);
    if (result != 0) ESP_LOGW(kLogTag, "notify failed: %d", result);
}

void Notify(const char* json) { NotifyOn(g_event_handle, g_event_subscribed, json); }

void NotifyWifi(const char* json) { NotifyOn(g_wifi_event_handle, g_wifi_subscribed, json); }

int CommandAccess(uint16_t, uint16_t, ble_gatt_access_ctxt* context, void*) {
    if (context->op != BLE_GATT_ACCESS_OP_WRITE_CHR || g_controller == nullptr) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    const uint16_t length = OS_MBUF_PKTLEN(context->om);
    if (length == 0 || length > kMaxRequestLength) return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    char request[kMaxRequestLength + 1] = {};
    if (ble_hs_mbuf_to_flat(context->om, request, length, nullptr) != 0) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    request[length] = '\0';
    char response[kMaxResponseLength + 1];
    g_controller->HandleRequest(request, response, sizeof(response));
    // Protocol errors are reported in the response, not as ATT errors, so the
    // client always gets a machine-readable reason.
    Notify(response);
    return 0;
}

int EventAccess(uint16_t, uint16_t, ble_gatt_access_ctxt* context, void*) {
    if (context->op != BLE_GATT_ACCESS_OP_READ_CHR || g_controller == nullptr) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    char status[kMaxResponseLength + 1];
    g_controller->BuildStatus(status, sizeof(status));
    return AppendText(context->om, status);
}

int InfoAccess(uint16_t, uint16_t, ble_gatt_access_ctxt* context, void*) {
    if (context->op != BLE_GATT_ACCESS_OP_READ_CHR || g_controller == nullptr) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    char info[240];
    g_controller->BuildInfo(info, sizeof(info));
    return AppendText(context->om, info);
}

int OtaDataAccess(uint16_t, uint16_t, ble_gatt_access_ctxt* context, void*) {
    if (context->op != BLE_GATT_ACCESS_OP_WRITE_CHR || g_controller == nullptr) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    const uint16_t length = OS_MBUF_PKTLEN(context->om);
    // Static buffer avoids putting 516 bytes on the NimBLE host task stack.
    static uint8_t packet[516];
    if (length <= 4 || length > sizeof(packet)) return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    if (ble_hs_mbuf_to_flat(context->om, packet, length, nullptr) != 0) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    g_controller->HandleOtaData(packet, length);
    return 0;
}

int WifiRequestAccess(uint16_t, uint16_t, ble_gatt_access_ctxt* context, void*) {
    if (context->op != BLE_GATT_ACCESS_OP_WRITE_CHR || g_controller == nullptr) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    const uint16_t length = OS_MBUF_PKTLEN(context->om);
    if (length == 0 || length > kMaxWifiRequestLength) {
        return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }
    char request[kMaxWifiRequestLength + 1] = {};
    if (ble_hs_mbuf_to_flat(context->om, request, length, nullptr) != 0) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    request[length] = '\0';
    char response[kMaxWifiMessageLength];
    g_controller->HandleWifiRequest(request, response, sizeof(response));
    NotifyWifi(response);
    return 0;
}

int WifiEventAccess(uint16_t, uint16_t, ble_gatt_access_ctxt* context, void*) {
    if (context->op != BLE_GATT_ACCESS_OP_READ_CHR || g_controller == nullptr) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    char status[kMaxWifiMessageLength];
    g_controller->BuildWifiStatusEvent(status, sizeof(status));
    return AppendText(context->om, status);
}

void BuildGattTable() {
    memset(g_characteristics, 0, sizeof(g_characteristics));
    memset(g_wifi_characteristics, 0, sizeof(g_wifi_characteristics));
    memset(g_services, 0, sizeof(g_services));
    g_characteristics[0].uuid = &kCommandUuid.u;
    g_characteristics[0].access_cb = CommandAccess;
    g_characteristics[0].flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP;
    g_characteristics[1].uuid = &kEventUuid.u;
    g_characteristics[1].access_cb = EventAccess;
    g_characteristics[1].flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY;
    g_characteristics[1].val_handle = &g_event_handle;
    g_characteristics[2].uuid = &kInfoUuid.u;
    g_characteristics[2].access_cb = InfoAccess;
    g_characteristics[2].flags = BLE_GATT_CHR_F_READ;
    g_characteristics[3].uuid = &kOtaDataUuid.u;
    g_characteristics[3].access_cb = OtaDataAccess;
    g_characteristics[3].flags = BLE_GATT_CHR_F_WRITE_NO_RSP;
    g_services[0].type = BLE_GATT_SVC_TYPE_PRIMARY;
    g_services[0].uuid = &kServiceUuid.u;
    g_services[0].characteristics = g_characteristics;

    // Wi-Fi provisioning: every access needs an encrypted, MITM-protected link,
    // so the first access triggers passkey pairing.
    g_wifi_characteristics[0].uuid = &kWifiRequestUuid.u;
    g_wifi_characteristics[0].access_cb = WifiRequestAccess;
    g_wifi_characteristics[0].flags =
        BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC | BLE_GATT_CHR_F_WRITE_AUTHEN;
    g_wifi_characteristics[1].uuid = &kWifiEventUuid.u;
    g_wifi_characteristics[1].access_cb = WifiEventAccess;
    g_wifi_characteristics[1].flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC |
                                      BLE_GATT_CHR_F_READ_AUTHEN | BLE_GATT_CHR_F_NOTIFY;
    g_wifi_characteristics[1].val_handle = &g_wifi_event_handle;
    g_services[1].type = BLE_GATT_SVC_TYPE_PRIMARY;
    g_services[1].uuid = &kWifiServiceUuid.u;
    g_services[1].characteristics = g_wifi_characteristics;
}

void Advertise();

int GapEvent(ble_gap_event* event, void*) {
    switch (event->type) {
        case BLE_GAP_EVENT_CONNECT:
            if (event->connect.status == 0) {
                g_conn_handle = event->connect.conn_handle;
                ESP_LOGI(kLogTag, "BLE client connected");
            } else {
                Advertise();
            }
            break;
        case BLE_GAP_EVENT_DISCONNECT:
            ESP_LOGW(kLogTag, "BLE disconnected (reason %d); stopping robot",
                     event->disconnect.reason);
            g_conn_handle = BLE_HS_CONN_HANDLE_NONE;
            g_event_subscribed = false;
            g_wifi_subscribed = false;
            if (g_controller != nullptr) {
                g_controller->StopMotion();
                g_controller->OnPairingFinished();
            }
            Advertise();
            break;
        case BLE_GAP_EVENT_SUBSCRIBE:
            if (event->subscribe.attr_handle == g_event_handle) {
                g_event_subscribed = event->subscribe.cur_notify != 0;
                // Send the current pose right away to a new subscriber.
                if (g_event_subscribed) {
                    g_force_joints = true;
                    g_force_battery = true;
                }
            } else if (event->subscribe.attr_handle == g_wifi_event_handle) {
                g_wifi_subscribed = event->subscribe.cur_notify != 0;
            }
            break;
        case BLE_GAP_EVENT_PASSKEY_ACTION:
            if (event->passkey.params.action == BLE_SM_IOACT_DISP) {
                ble_sm_io io = {};
                io.action = BLE_SM_IOACT_DISP;
                io.passkey = esp_random() % 1000000;
                const int result = ble_sm_inject_io(event->passkey.conn_handle, &io);
                if (result != 0) ESP_LOGE(kLogTag, "passkey injection failed: %d", result);
                if (g_controller != nullptr) g_controller->OnPasskey(io.passkey);
            }
            break;
        case BLE_GAP_EVENT_ENC_CHANGE:
            ESP_LOGI(kLogTag, "link encryption %s (status %d)",
                     event->enc_change.status == 0 ? "on" : "failed", event->enc_change.status);
            if (g_controller != nullptr) g_controller->OnPairingFinished();
            break;
        case BLE_GAP_EVENT_REPEAT_PAIRING: {
            // The phone lost its bond (e.g. "forget device"): drop ours and re-pair.
            ble_gap_conn_desc description;
            if (ble_gap_conn_find(event->repeat_pairing.conn_handle, &description) == 0) {
                ble_store_util_delete_peer(&description.peer_id_addr);
            }
            return BLE_GAP_REPEAT_PAIRING_RETRY;
        }
        case BLE_GAP_EVENT_MTU:
            ESP_LOGI(kLogTag, "ATT MTU %u", event->mtu.value);
            break;
        case BLE_GAP_EVENT_ADV_COMPLETE:
            Advertise();
            break;
        default:
            break;
    }
    return 0;
}

void Advertise() {
    // Advertising data: flags + 128-bit service UUID (21 of 31 bytes).
    ble_hs_adv_fields fields = {};
    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    fields.uuids128 = &kServiceUuid;
    fields.num_uuids128 = 1;
    fields.uuids128_is_complete = 1;
    int result = ble_gap_adv_set_fields(&fields);
    if (result != 0) {
        ESP_LOGE(kLogTag, "set advertising data failed: %d", result);
        return;
    }
    // Scan response: complete local name.
    ble_hs_adv_fields response = {};
    response.name = reinterpret_cast<const uint8_t*>(g_device_name);
    response.name_len = strlen(g_device_name);
    response.name_is_complete = 1;
    result = ble_gap_adv_rsp_set_fields(&response);
    if (result != 0) {
        ESP_LOGE(kLogTag, "set scan response failed: %d", result);
        return;
    }
    ble_gap_adv_params parameters = {};
    parameters.conn_mode = BLE_GAP_CONN_MODE_UND;
    parameters.disc_mode = BLE_GAP_DISC_MODE_GEN;
    result = ble_gap_adv_start(g_own_address_type, nullptr, BLE_HS_FOREVER, &parameters,
                               GapEvent, nullptr);
    if (result != 0 && result != BLE_HS_EALREADY) {
        ESP_LOGE(kLogTag, "advertising failed: %d", result);
    }
}

void OnSync() {
    if (ble_hs_id_infer_auto(0, &g_own_address_type) != 0) {
        ESP_LOGE(kLogTag, "no usable BLE address");
        return;
    }
    uint8_t address[6] = {};
    ble_hs_id_copy_addr(g_own_address_type, address, nullptr);
    // address[] is little-endian; the suffix matches the last two bytes of the MAC.
    snprintf(g_device_name, sizeof(g_device_name), "Sesame-%02X%02X", address[1], address[0]);
    ble_svc_gap_device_name_set(g_device_name);
    ESP_LOGI(kLogTag, "BLE advertising as %s", g_device_name);
    Advertise();
}

void JointTimer(void*) {
    if (g_controller == nullptr || g_conn_handle == BLE_HS_CONN_HANDLE_NONE ||
        !g_event_subscribed) {
        return;
    }
    g_controller->PublishJoints(g_force_joints.exchange(false));
    g_controller->PublishBattery(g_force_battery.exchange(false));
}

void OnReset(int reason) {
    ESP_LOGW(kLogTag, "BLE host reset: %d", reason);
}

void HostTask(void*) {
    nimble_port_run();
    nimble_port_freertos_deinit();
}

// Decodes standard padded base64 into `output`; returns the byte count, or -1
// if the input is malformed or does not fit.
int DecodeBase64(const char* input, uint8_t* output, size_t output_size) {
    auto value = [](char c) -> int {
        if (c >= 'A' && c <= 'Z') return c - 'A';
        if (c >= 'a' && c <= 'z') return c - 'a' + 26;
        if (c >= '0' && c <= '9') return c - '0' + 52;
        if (c == '+') return 62;
        if (c == '/') return 63;
        return -1;
    };
    const size_t length = strlen(input);
    if (length % 4 != 0) return -1;
    size_t written = 0;
    for (size_t i = 0; i < length; i += 4) {
        const bool last = i + 4 == length;
        const int pad = last ? (input[i + 3] == '=') + (input[i + 2] == '=') : 0;
        if (pad == 1 && input[i + 2] == '=') return -1;
        uint32_t bits = 0;
        for (int j = 0; j < 4; ++j) {
            const int v = j >= 4 - pad ? 0 : value(input[i + j]);
            if (v < 0) return -1;
            bits = (bits << 6) | static_cast<uint32_t>(v);
        }
        const int count = 3 - pad;
        if (written + count > output_size) return -1;
        for (int j = 0; j < count; ++j) output[written++] = static_cast<uint8_t>(bits >> (16 - 8 * j));
    }
    return static_cast<int>(written);
}

// Writes {"v":1[,"id":N],"ok":...} followed by `extra` (already a JSON
// fragment starting with ',' or empty).
const char* SubmitError(esp_err_t result) {
    if (result == ESP_OK) return nullptr;
    return result == ESP_ERR_NOT_ALLOWED ? "battery_low" : "busy";
}

void WriteResponse(char* output, size_t output_size, bool has_id, uint32_t id, bool ok,
                   const char* error, const char* extra = "") {
    char id_field[20] = "";
    if (has_id) snprintf(id_field, sizeof(id_field), ",\"id\":%lu", static_cast<unsigned long>(id));
    if (ok) {
        snprintf(output, output_size, "{\"v\":%u%s,\"ok\":true%s}", BleController::kProtocolVersion,
                 id_field, extra);
    } else {
        snprintf(output, output_size, "{\"v\":%u%s,\"ok\":false,\"error\":\"%s\"}",
                 BleController::kProtocolVersion, id_field, error);
    }
}

}  // namespace

esp_err_t BleController::Start() {
    g_controller = this;
    ESP_RETURN_ON_ERROR(nimble_port_init(), kLogTag, "initialize NimBLE");
    ble_hs_cfg.sync_cb = OnSync;
    ble_hs_cfg.reset_cb = OnReset;
    // LE Secure Connections with a displayed passkey (the OLED), bonded so the
    // phone pairs once. Only the Wi-Fi service requires it.
    ble_hs_cfg.sm_io_cap = BLE_SM_IO_CAP_DISP_ONLY;
    ble_hs_cfg.sm_bonding = 1;
    ble_hs_cfg.sm_mitm = 1;
    ble_hs_cfg.sm_sc = 1;
    ble_hs_cfg.sm_our_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_hs_cfg.sm_their_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_hs_cfg.store_status_cb = ble_store_util_status_rr;
    ble_store_config_init();
    wifi_.SetListener(this);
    if (camera_link_ != nullptr) {
        // The camera's address is part of wifi.status; resend it on change.
        camera_link_->SetListener(
            [](void* context) {
                auto* self = static_cast<BleController*>(context);
                self->OnWifiStatus(self->wifi_.status());
            },
            this);
    }
    ble_svc_gap_init();
    ble_svc_gatt_init();
    BuildGattTable();
    int result = ble_gatts_count_cfg(g_services);
    if (result == 0) result = ble_gatts_add_svcs(g_services);
    if (result != 0) {
        ESP_LOGE(kLogTag, "register GATT services failed: %d", result);
        return ESP_FAIL;
    }
    nimble_port_freertos_init(HostTask);

    const esp_timer_create_args_t timer_args = {
        .callback = JointTimer,
        .arg = nullptr,
        .dispatch_method = ESP_TIMER_TASK,
        .name = "ble_joints",
        .skip_unhandled_events = true,
    };
    ESP_RETURN_ON_ERROR(esp_timer_create(&timer_args, &g_joint_timer), kLogTag,
                        "create joint timer");
    ESP_RETURN_ON_ERROR(esp_timer_start_periodic(g_joint_timer, kJointPeriodUs), kLogTag,
                        "start joint timer");
    return ESP_OK;
}

void BleController::PublishJoints(bool force) {
    std::array<int, kJointCount> angles{};
    for (size_t i = 0; i < kJointCount; ++i) {
        angles[i] = servos_.LastLogicalAngle(static_cast<Joint>(i));
    }
    if (!force && angles == published_angles_) return;
    published_angles_ = angles;
    // Channel order R1 R2 L1 L2 R4 R3 L3 L4; -1 means the output is disabled.
    char json[96];
    int length = snprintf(json, sizeof(json), "{\"v\":%u,\"event\":\"joints\",\"a\":[",
                          kProtocolVersion);
    for (size_t i = 0; i < kJointCount; ++i) {
        length += snprintf(json + length, sizeof(json) - length, "%s%d", i == 0 ? "" : ",",
                           angles[i]);
    }
    snprintf(json + length, sizeof(json) - length, "]}");
    Notify(json);
}

void BleController::PublishBattery(bool force) {
    if (!power_.present()) return;
    const PowerStatus power = power_.status();
    const int64_t now = esp_timer_get_time();
    const PowerStatus& last = published_power_;
    const bool changed = power.valid != last.valid || power.battery != last.battery ||
                         power.usb != last.usb || power.charge != last.charge ||
                         power.level != last.level || power.faults != last.faults ||
                         power.percent != last.percent;
    if (!force && !changed && now - battery_published_us_ < kBatteryRefreshUs) return;
    published_power_ = power;
    battery_published_us_ = now;
    char fields[128];
    FormatPowerFields(power, fields, sizeof(fields));
    char json[kMaxResponseLength + 1];
    snprintf(json, sizeof(json), "{\"v\":%u,\"event\":\"battery\",%s}", kProtocolVersion,
             fields);
    Notify(json);
}

void BleController::StopMotion() {
    // Roam mode keeps running on the robot after the phone disconnects; normal
    // remote control still stops immediately for safety.
    if (!motion_.roam()) {
        motion_.Submit({MotionCommand::Stop, Joint::R1, 90});
    }
    // A held gimbal arrow must not keep turning after the link drops.
    gimbal_.Halt();
    if (art_store_ != nullptr) art_store_->AbortWrite();
    if (ota_ != nullptr) ota_->Abort();
}

void BleController::BuildStatus(char* output, size_t output_size) const {
    snprintf(output, output_size,
             "{\"v\":%u,\"currentCommand\":\"%s\",\"currentFace\":\"%s\","
             "\"faceStyle\":\"%s\",\"roam\":%s}",
             kProtocolVersion, motion_.CurrentCommandName(), faces_.CurrentFaceName(),
             FaceStyleName(faces_.style()), motion_.roam() ? "true" : "false");
}

void BleController::BuildInfo(char* output, size_t output_size) const {
    const bool has_art = art_store_ != nullptr && art_store_->ready();
    const bool has_ota = ota_ != nullptr && ota_->supported();
    snprintf(output, output_size,
             "{\"v\":%u,\"name\":\"%s\",\"model\":\"sesame\",\"fw\":\"%.24s\","
             "\"caps\":[\"control\",\"status\",\"selftest\",\"joints\",\"wifi\",\"notice\","
             "\"gimbal\",\"canvas\",\"roam\"%s%s%s%s%s%s]}",
             kProtocolVersion, g_device_name, esp_app_get_description()->version,
             FaceController::SupportsColor() ? ",\"faceStyle\"" : "",
             FaceController::SupportsColor() ? ",\"clock\"" : "",
             CameraScreen::supported() ? ",\"camScreen\"" : "",
             has_art ? ",\"art\"" : "",
             has_ota ? ",\"ota\"" : "",
             power_.present() ? ",\"battery\"" : "");
}

void BleController::HandleRequest(const char* request, char* response, size_t response_size) {
    uint32_t id = 0;
    const bool has_id = ExtractJsonUint(request, "id", &id);
    char op[16] = {};
    if (!ExtractJsonString(request, "op", op, sizeof(op))) {
        WriteResponse(response, response_size, has_id, id, false, "bad_request");
        return;
    }

    if (strcmp(op, "ping") == 0) {
        WriteResponse(response, response_size, has_id, id, true, nullptr);
        return;
    }
    if (strcmp(op, "time.sync") == 0) {
        uint32_t ts = 0;
        int32_t tz = ClockFace::TimeZoneOffsetSec();
        if (!ExtractJsonUint(request, "ts", &ts) || ts < 1700000000U) {
            WriteResponse(response, response_size, has_id, id, false, "bad_request");
            return;
        }
        ExtractJsonInt(request, "tz", &tz);
        ClockFace::SyncTime(static_cast<int64_t>(ts), tz);
        WriteResponse(response, response_size, has_id, id, true, nullptr);
        return;
    }
    if (strcmp(op, "status") == 0) {
        char extra[160];
        snprintf(extra, sizeof(extra),
                 ",\"currentCommand\":\"%s\",\"currentFace\":\"%s\",\"faceStyle\":\"%s\","
                 "\"roam\":%s",
                 motion_.CurrentCommandName(), faces_.CurrentFaceName(),
                 FaceStyleName(faces_.style()), motion_.roam() ? "true" : "false");
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
        return;
    }
    if (strcmp(op, "roam") == 0) {
        uint32_t on = 0;
        const char* error = nullptr;
        if (ExtractJsonUint(request, "on", &on)) {
            if (on > 1) {
                error = "bad_request";
            } else {
                error = SubmitError(motion_.SetRoam(on == 1));
            }
        }
        char extra[16];
        snprintf(extra, sizeof(extra), ",\"on\":%s", motion_.roam() ? "true" : "false");
        WriteResponse(response, response_size, has_id, id, error == nullptr, error,
                      error == nullptr ? extra : "");
        return;
    }
    if (strcmp(op, "battery") == 0) {
        if (!power_.present()) {
            WriteResponse(response, response_size, has_id, id, false, "battery_unavailable");
            return;
        }
        char extra[160] = ",";
        FormatPowerFields(power_.status(), extra + 1, sizeof(extra) - 1);
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
        return;
    }
    if (strcmp(op, "selftest") == 0) {
        if (!servos_.ready()) {
            WriteResponse(response, response_size, has_id, id, false, "driver_unavailable");
            return;
        }
        const ServoSelfTestResult result = servos_.SelfTest();
        char extra[128];
        int length = snprintf(extra, sizeof(extra), ",\"driver\":%s,\"joints\":{",
                              result.driver_ok ? "true" : "false");
        for (size_t i = 0; i < kJointCount; ++i) {
            length += snprintf(extra + length, sizeof(extra) - length, "%s\"%s\":%d",
                               i == 0 ? "" : ",", JointName(static_cast<Joint>(i)),
                               (result.channel_ok_mask >> i) & 1);
        }
        snprintf(extra + length, sizeof(extra) - length, "}");
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
        return;
    }
    if (strcmp(op, "wiggle") == 0) {
        char name[8] = {};
        MotionRequest motion;
        motion.command = MotionCommand::TestJoint;
        if (!ExtractJsonString(request, "joint", name, sizeof(name)) ||
            !ParseJoint(name, &motion.joint)) {
            WriteResponse(response, response_size, has_id, id, false, "unknown_joint");
        } else if (!servos_.ready()) {
            WriteResponse(response, response_size, has_id, id, false, "driver_unavailable");
        } else {
            const char* error = SubmitError(motion_.Submit(motion));
            WriteResponse(response, response_size, has_id, id, error == nullptr, error);
        }
        return;
    }
    if (strcmp(op, "notice") == 0 || strcmp(op, "notice.show") == 0) {
        HandleNotice(op, request, has_id, id, response, response_size);
        return;
    }
    if (strncmp(op, "canvas", 6) == 0) {
        HandleCanvas(op, request, has_id, id, response, response_size);
        return;
    }
    if (strncmp(op, "art.", 4) == 0) {
        HandleArt(op, request, has_id, id, response, response_size);
        return;
    }
    if (strncmp(op, "ota.", 4) == 0) {
        HandleOta(op, request, has_id, id, response, response_size);
        return;
    }
    if (strcmp(op, "gimbal") == 0) {
        HandleGimbal(request, has_id, id, response, response_size);
        return;
    }
    if (strcmp(op, "face.style") == 0) {
        // Optional `style` switches the face set; the reply carries the
        // style in use either way.
        char name[12] = {};
        FaceStyle style = faces_.style();
        const char* error = nullptr;
        if (ExtractJsonString(request, "style", name, sizeof(name))) {
            if (!ParseFaceStyle(name, &style)) {
                error = "bad_request";
            } else if (style == FaceStyle::Color && !FaceController::SupportsColor()) {
                error = "unsupported_style";
            } else if (faces_.SetStyle(style) != ESP_OK) {
                error = "display_unavailable";
            }
        }
        char extra[32];
        snprintf(extra, sizeof(extra), ",\"faceStyle\":\"%s\"", FaceStyleName(faces_.style()));
        WriteResponse(response, response_size, has_id, id, error == nullptr, error,
                      error == nullptr ? extra : "");
        return;
    }
    if (strcmp(op, "cam.screen") == 0) {
        uint32_t on = 0;
        const char* error = nullptr;
        if (ExtractJsonUint(request, "on", &on)) {
            if (on > 1) {
                error = "bad_request";
            } else {
                const esp_err_t err = camera_screen_.SetEnabled(on == 1);
                if (err == ESP_ERR_NOT_SUPPORTED) {
                    error = "unsupported_op";
                } else if (err == ESP_ERR_NOT_FOUND) {
                    error = "camera_offline";
                } else if (err == ESP_ERR_INVALID_STATE) {
                    error = "display_unavailable";
                } else if (err != ESP_OK) {
                    error = "busy";
                }
            }
        }
        char extra[16];
        snprintf(extra, sizeof(extra), ",\"on\":%s", camera_screen_.enabled() ? "true" : "false");
        WriteResponse(response, response_size, has_id, id, error == nullptr, error,
                      error == nullptr ? extra : "");
        return;
    }
    if (strcmp(op, "control") != 0) {
        WriteResponse(response, response_size, has_id, id, false, "unsupported_op");
        return;
    }

    // Same semantics as POST /api/command.
    char command[32] = {};
    char face[32] = {};
    const bool has_command = ExtractJsonString(request, "command", command, sizeof(command));
    const bool has_face = ExtractJsonString(request, "face", face, sizeof(face));
    MotionRequest motion;
    const char* error = nullptr;
    if (!has_command && !has_face) {
        error = "bad_request";
    } else if (has_command && !ParseMotionCommand(command, &motion.command)) {
        error = "unknown_command";
    } else if (has_face && !faces_.HasFace(face)) {
        error = "unknown_face";
    } else if (has_face && !faces_.ready()) {
        error = "display_unavailable";
    } else if (has_command) {
        if (has_face) strlcpy(motion.face_override, face, sizeof(motion.face_override));
        error = SubmitError(motion_.Submit(motion));
    } else {
        // Explicit user face selection toggles persistent clock mode.
        const bool want_clock = strcasecmp(face, "clock") == 0;
        if (!want_clock) faces_.SetClockMode(false);
        if (faces_.SetFace(face) != ESP_OK) {
            error = "display_unavailable";
        }
    }
    WriteResponse(response, response_size, has_id, id, error == nullptr, error);
}

void BleController::HandleCanvas(const char* op, const char* request, bool has_id, uint32_t id,
                                 char* response, size_t response_size) {
    const char* error = nullptr;
    if (!faces_.ready()) {
        error = "display_unavailable";
    } else if (strcmp(op, "canvas.clear") == 0) {
        uint32_t background = 0;
        ExtractJsonUint(request, "bg", &background);
        if (background > 0xFFFFFF) {
            error = "bad_request";
        } else if (faces_.ClearCanvas(background) != ESP_OK) {
            error = "display_unavailable";
        }
    } else if (strcmp(op, "canvas") == 0) {
        // `p` lists cell indexes (y * 16 + x) as two hex digits each.
        char cells_hex[kMaxRequestLength] = {};
        uint8_t cells[kMaxRequestLength / 2];
        uint32_t rgb = 0;
        size_t count = 0;
        bool valid = ExtractJsonUint(request, "rgb", &rgb) && rgb <= 0xFFFFFF &&
                     ExtractJsonString(request, "p", cells_hex, sizeof(cells_hex));
        const size_t length = valid ? strlen(cells_hex) : 0;
        valid = valid && length > 0 && length % 2 == 0;
        auto nibble = [](char c) -> int {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return c - 'a' + 10;
            if (c >= 'A' && c <= 'F') return c - 'A' + 10;
            return -1;
        };
        for (size_t i = 0; valid && i < length; i += 2) {
            const int high = nibble(cells_hex[i]);
            const int low = nibble(cells_hex[i + 1]);
            valid = high >= 0 && low >= 0;
            cells[count++] = static_cast<uint8_t>(high * 16 + low);
        }
        if (!valid) {
            error = "bad_request";
        } else if (faces_.PaintCanvas(rgb, cells, count) != ESP_OK) {
            error = "display_unavailable";
        }
    } else if (strcmp(op, "canvas.show") == 0) {
        uint32_t duration_ms = kDefaultNoticeMs;
        if (ExtractJsonUint(request, "ms", &duration_ms)) {
            duration_ms = std::clamp<uint32_t>(duration_ms, kMinNoticeMs, kMaxNoticeMs);
        }
        if (faces_.ShowCanvas(duration_ms) != ESP_OK) error = "display_unavailable";
    } else if (strcmp(op, "canvas.close") == 0) {
        if (faces_.CloseCanvas() != ESP_OK) error = "display_unavailable";
    } else {
        error = "unsupported_op";
    }
    WriteResponse(response, response_size, has_id, id, error == nullptr, error);
}

void BleController::HandleArt(const char* op, const char* request, bool has_id, uint32_t id,
                              char* response, size_t response_size) {
    if (art_store_ == nullptr || !art_store_->ready()) {
        WriteResponse(response, response_size, has_id, id, false, "unsupported_op");
        return;
    }
    if (strcmp(op, "art.info") == 0) {
        const ArtPackInfo info = art_store_->info();
        char extra[64];
        snprintf(extra, sizeof(extra), ",\"ver\":%lu,\"count\":%u,\"crc\":%lu",
                 static_cast<unsigned long>(info.version), info.count,
                 static_cast<unsigned long>(info.crc32));
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
        return;
    }
    if (strcmp(op, "art.begin") == 0) {
        uint32_t size = 0;
        uint32_t crc = 0;
        if (!ExtractJsonUint(request, "size", &size) || !ExtractJsonUint(request, "crc", &crc)) {
            WriteResponse(response, response_size, has_id, id, false, "bad_request");
            return;
        }
        const esp_err_t err = art_store_->BeginWrite(size, crc);
        WriteResponse(response, response_size, has_id, id, err == ESP_OK,
                      err == ESP_OK ? nullptr : "bad_request");
        return;
    }
    if (strcmp(op, "art.write") == 0) {
        uint32_t at = 0;
        char data[kMaxRequestLength] = {};
        uint8_t bytes[kMaxRequestLength];
        int count = -1;
        if (ExtractJsonUint(request, "at", &at) &&
            ExtractJsonString(request, "data", data, sizeof(data))) {
            count = DecodeBase64(data, bytes, sizeof(bytes));
        }
        if (count <= 0) {
            WriteResponse(response, response_size, has_id, id, false, "bad_request");
            return;
        }
        const esp_err_t err = art_store_->WriteChunk(at, bytes, static_cast<size_t>(count));
        WriteResponse(response, response_size, has_id, id, err == ESP_OK,
                      err == ESP_OK ? nullptr : "bad_request");
        return;
    }
    if (strcmp(op, "art.commit") == 0) {
        const esp_err_t err = art_store_->Commit();
        if (err != ESP_OK) {
            WriteResponse(response, response_size, has_id, id, false, "bad_request");
            return;
        }
        const ArtPackInfo info = art_store_->info();
        char extra[64];
        snprintf(extra, sizeof(extra), ",\"ver\":%lu,\"count\":%u,\"crc\":%lu",
                 static_cast<unsigned long>(info.version), info.count,
                 static_cast<unsigned long>(info.crc32));
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
        return;
    }
    WriteResponse(response, response_size, has_id, id, false, "unsupported_op");
}

void BleController::HandleOta(const char* op, const char* request, bool has_id, uint32_t id,
                              char* response, size_t response_size) {
    if (ota_ == nullptr || !ota_->supported()) {
        WriteResponse(response, response_size, has_id, id, false, "unsupported_op");
        return;
    }
    if (strcmp(op, "ota.begin") == 0) {
        uint32_t size = 0;
        uint32_t crc = 0;
        if (!ExtractJsonUint(request, "size", &size) || !ExtractJsonUint(request, "crc", &crc)) {
            WriteResponse(response, response_size, has_id, id, false, "bad_request");
            return;
        }
        // Halt motion and gimbal so servos stay still while writing flash.
        motion_.Submit({MotionCommand::Stop, Joint::R1, 90});
        gimbal_.Halt();
        const esp_err_t err = ota_->Begin(size, crc);
        if (err != ESP_OK) {
            WriteResponse(response, response_size, has_id, id, false,
                          err == ESP_ERR_INVALID_SIZE ? "bad_request" : "ota_failed");
            return;
        }
        WriteResponse(response, response_size, has_id, id, true, nullptr, ",\"window\":8192");
        return;
    }
    if (strcmp(op, "ota.sync") == 0) {
        char extra[48];
        snprintf(extra, sizeof(extra), ",\"written\":%lu,\"active\":%s",
                 static_cast<unsigned long>(ota_->written()), ota_->active() ? "true" : "false");
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
        return;
    }
    if (strcmp(op, "ota.commit") == 0) {
        const esp_err_t err = ota_->Commit();
        if (err != ESP_OK) {
            const char* reason = "ota_failed";
            if (err == ESP_ERR_INVALID_CRC) reason = "crc_mismatch";
            else if (err == ESP_ERR_INVALID_SIZE) reason = "size_mismatch";
            WriteResponse(response, response_size, has_id, id, false, reason);
            return;
        }
        WriteResponse(response, response_size, has_id, id, true, nullptr);
        return;
    }
    if (strcmp(op, "ota.abort") == 0) {
        ota_->Abort();
        WriteResponse(response, response_size, has_id, id, true, nullptr);
        return;
    }
    WriteResponse(response, response_size, has_id, id, false, "unsupported_op");
}

void BleController::HandleOtaData(const uint8_t* data, size_t length) {
    if (ota_ != nullptr) ota_->WritePacket(data, length);
}

void BleController::HandleNotice(const char* op, const char* request, bool has_id, uint32_t id,
                                 char* response, size_t response_size) {
    if (strcmp(op, "notice") == 0) {
        // One chunk of the bitmap at byte offset `at`; offset 0 starts a new one.
        char data[kMaxRequestLength] = {};
        uint32_t at = 0;
        uint8_t bytes[kMaxRequestLength];
        int count = -1;
        if (ExtractJsonUint(request, "at", &at) && at < notice_.size() &&
            ExtractJsonString(request, "data", data, sizeof(data))) {
            count = DecodeBase64(data, bytes, sizeof(bytes));
        }
        if (count <= 0 || at + count > notice_.size()) {
            WriteResponse(response, response_size, has_id, id, false, "bad_request");
            return;
        }
        if (at == 0) notice_.fill(0);
        memcpy(notice_.data() + at, bytes, count);
        WriteResponse(response, response_size, has_id, id, true, nullptr);
        return;
    }

    // notice.show: display the bitmap for `ms` (default 10 s) and optionally
    // run a motion that leaves the screen alone, if the robot is idle.
    uint32_t duration_ms = kDefaultNoticeMs;
    if (ExtractJsonUint(request, "ms", &duration_ms)) {
        duration_ms = std::clamp<uint32_t>(duration_ms, kMinNoticeMs, kMaxNoticeMs);
    }
    char command[32] = {};
    MotionRequest motion;
    motion.keep_face = true;
    const bool has_command = ExtractJsonString(request, "command", command, sizeof(command));
    const char* error = nullptr;
    if (has_command && !ParseMotionCommand(command, &motion.command)) {
        error = "unknown_command";
    } else if (!faces_.ready() || faces_.ShowNotice(notice_.data(), duration_ms) != ESP_OK) {
        error = "display_unavailable";
    } else if (has_command && strcmp(motion_.CurrentCommandName(), "stop") == 0 &&
               motion_.Submit(motion) != ESP_OK) {
        // The motion is skipped while another one runs, so a notice never
        // interrupts the user driving the robot.
        error = "busy";
    }
    WriteResponse(response, response_size, has_id, id, error == nullptr, error);
}

void BleController::HandleGimbal(const char* request, bool has_id, uint32_t id,
                                 char* response, size_t response_size) {
    const char* error = !servos_.ready()         ? "driver_unavailable"
                        : motion_.power_locked() ? "battery_low"
                                                 : gimbal_.ApplyJson(request);
    if (error != nullptr) {
        WriteResponse(response, response_size, has_id, id, false, error);
        return;
    }
    char extra[40];
    snprintf(extra, sizeof(extra), ",\"pan\":%d,\"tilt\":%d",
             gimbal_.Angle(GimbalAxis::Pan), gimbal_.Angle(GimbalAxis::Tilt));
    WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
}

namespace {

// Appends ,"state":..,"ssid":..,"ip":..,"rssi":..,"reason":.. to `output`,
// plus the ESP32-CAM module's ,"camIp":..,"camLink":..,"camWifi":..,"camRssi":..
// when the camera is a separate module.
void AppendWifiFields(const WifiStatus& status, const CameraLink* camera_link, char* output,
                      size_t output_size) {
    char ssid[200];
    if (!EscapeJsonString(status.ssid, ssid, sizeof(ssid))) ssid[0] = '\0';
    size_t used = strlen(output);
    snprintf(output + used, output_size - used,
             ",\"state\":\"%s\",\"ssid\":\"%s\",\"ip\":\"%s\",\"rssi\":%d,\"reason\":%u",
             WifiStateName(status.state), ssid, status.ip, status.rssi, status.reason);
    if (camera_link == nullptr) return;
    const CameraLinkStatus camera = camera_link->status();
    used = strlen(output);
    snprintf(output + used, output_size - used,
             ",\"camIp\":\"%s\",\"camLink\":%s,\"camWifi\":\"%s\",\"camRssi\":%d",
             camera.ip, camera.online ? "true" : "false",
             camlink::CameraWifiStateName(camera.state), camera.rssi);
}

}  // namespace

void BleController::HandleWifiRequest(const char* request, char* response, size_t response_size) {
    uint32_t id = 0;
    const bool has_id = ExtractJsonUint(request, "id", &id);
    char op[16] = {};
    if (!ExtractJsonString(request, "op", op, sizeof(op))) {
        WriteResponse(response, response_size, has_id, id, false, "bad_request");
        return;
    }
    if (strcmp(op, "wifi.status") == 0) {
        char extra[kMaxWifiMessageLength] = "";
        AppendWifiFields(wifi_.status(), camera_link_, extra, sizeof(extra));
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
    } else if (strcmp(op, "wifi.scan") == 0) {
        // Results follow as wifi.ap events and a final wifi.scan event.
        const bool ok = wifi_.StartScan() == ESP_OK;
        WriteResponse(response, response_size, has_id, id, ok, ok ? nullptr : "busy");
    } else if (strcmp(op, "wifi.connect") == 0) {
        char ssid[33] = {};
        char password[65] = {};
        if (!ExtractJsonString(request, "ssid", ssid, sizeof(ssid))) {
            WriteResponse(response, response_size, has_id, id, false, "invalid_credentials");
            return;
        }
        // An absent or empty password selects an open network.
        if (!ExtractJsonString(request, "password", password, sizeof(password))) {
            password[0] = '\0';
        }
        const esp_err_t error = wifi_.Connect(ssid, password);
        memset(password, 0, sizeof(password));
        WriteResponse(response, response_size, has_id, id, error == ESP_OK,
                      error == ESP_ERR_INVALID_ARG ? "invalid_credentials" : "busy");
    } else if (strcmp(op, "wifi.forget") == 0) {
        const bool ok = wifi_.Forget() == ESP_OK;
        WriteResponse(response, response_size, has_id, id, ok, ok ? nullptr : "busy");
    } else if (strcmp(op, "cam.ota") == 0 && camera_link_ != nullptr) {
        // A one-time token for one ESP32-CAM firmware upload; it only leaves
        // the robot over this paired link and the encrypted camera link.
        uint8_t token[camlink::kOtaTokenLength];
        esp_fill_random(token, sizeof(token));
        if (camera_link_->GrantOta(token) != ESP_OK) {
            WriteResponse(response, response_size, has_id, id, false, "camera_offline");
            return;
        }
        char extra[64] = ",\"token\":\"";
        for (uint8_t byte : token) {
            snprintf(extra + strlen(extra), sizeof(extra) - strlen(extra), "%02x", byte);
        }
        strlcat(extra, "\"", sizeof(extra));
        memset(token, 0, sizeof(token));
        WriteResponse(response, response_size, has_id, id, true, nullptr, extra);
        memset(extra, 0, sizeof(extra));
    } else {
        WriteResponse(response, response_size, has_id, id, false, "unsupported_op");
    }
}

void BleController::BuildWifiStatusEvent(char* output, size_t output_size) const {
    snprintf(output, output_size, "{\"v\":%u,\"event\":\"wifi.status\"", kProtocolVersion);
    AppendWifiFields(wifi_.status(), camera_link_, output, output_size);
    const size_t used = strlen(output);
    snprintf(output + used, output_size - used, "}");
}

void BleController::OnWifiStatus(const WifiStatus&) {
    char json[kMaxWifiMessageLength];
    BuildWifiStatusEvent(json, sizeof(json));
    NotifyWifi(json);
}

void BleController::OnWifiScanDone(const WifiAccessPoint* points, size_t count) {
    char json[kMaxWifiMessageLength];
    for (size_t i = 0; i < count; ++i) {
        char ssid[200];
        if (!EscapeJsonString(points[i].ssid, ssid, sizeof(ssid))) continue;
        snprintf(json, sizeof(json),
                 "{\"v\":%u,\"event\":\"wifi.ap\",\"ssid\":\"%s\",\"rssi\":%d,\"secure\":%s}",
                 kProtocolVersion, ssid, points[i].rssi, points[i].secure ? "true" : "false");
        NotifyWifi(json);
    }
    snprintf(json, sizeof(json), "{\"v\":%u,\"event\":\"wifi.scan\",\"count\":%u}",
             kProtocolVersion, static_cast<unsigned>(count));
    NotifyWifi(json);
}

void BleController::OnPasskey(uint32_t passkey) {
    // Also logged so pairing works without the OLED.
    ESP_LOGW(kLogTag, "BLE pairing passkey: %06lu", static_cast<unsigned long>(passkey));
    showing_passkey_ = true;
    faces_.ShowPasskey(passkey);
}

void BleController::OnPairingFinished() {
    if (showing_passkey_.exchange(false)) faces_.EnterIdle();
}

}  // namespace sesame
