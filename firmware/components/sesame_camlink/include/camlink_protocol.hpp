#pragma once

#include <cstddef>
#include <cstdint>

extern "C" {
#include "esp_err.h"
}

// ESP-NOW link between the ESP32-S3 robot (master) and an ESP32-CAM camera
// module (slave). Shared by both firmwares; see firmware/espidf-cam/README.md.
//
// 1. The camera broadcasts Hello (with a fresh random challenge) until a
//    master answers. Without Wi-Fi it hops channels 1-13 to find the master.
// 2. The master answers with a broadcast HelloAck naming the camera and
//    echoing its challenge, then registers the camera as an encrypted peer.
// 3. The camera registers the master as an encrypted peer and sends Status
//    (its Wi-Fi state and IP) every 2 s.
// 4. The master pushes Credentials or Forget when the camera's network does
//    not match its own. Both echo the camera's current challenge, which the
//    camera replaces after each accepted command, so a recorded command
//    cannot be replayed.
// 5. The master sends OtaGrant (same challenge rule) when the App asks it,
//    over the paired BLE provisioning service, to update the camera: the
//    camera then accepts one firmware upload carrying that token over HTTP
//    for a short while (see firmware/espidf-cam/README.md).
//
// Every message carries a truncated HMAC-SHA256 over the sender's MAC and the
// message, keyed by the shared pairing key. Unicast frames are additionally
// encrypted by ESP-NOW (CCMP) with the same key, so the Wi-Fi password never
// crosses the air in clear text.
namespace sesame::camlink {

constexpr uint8_t kVersion = 1;
constexpr size_t kKeyLength = 16;
constexpr size_t kMacLength = 6;
constexpr size_t kChallengeLength = 8;
constexpr size_t kTagLength = 16;
constexpr size_t kOtaTokenLength = 16;
constexpr uint8_t kBroadcast[kMacLength] = {0xff, 0xff, 0xff, 0xff, 0xff, 0xff};

enum class MessageType : uint8_t {
    Hello = 1,        // camera -> broadcast
    HelloAck = 2,     // master -> broadcast
    Status = 3,       // camera -> master, encrypted
    Credentials = 4,  // master -> camera, encrypted
    Forget = 5,       // master -> camera, encrypted
    OtaGrant = 6,     // master -> camera, encrypted
};

enum class CameraWifiState : uint8_t {
    Unconfigured = 0,
    Connecting = 1,
    Connected = 2,
    Failed = 3,  // stored network rejected or not found; waiting for new credentials
};

struct __attribute__((packed)) Header {
    uint8_t magic[2];
    uint8_t version;
    uint8_t type;
};

struct __attribute__((packed)) Hello {
    Header header;
    uint8_t challenge[kChallengeLength];
    uint8_t tag[kTagLength];
};

struct __attribute__((packed)) HelloAck {
    Header header;
    uint8_t camera[kMacLength];
    uint8_t challenge[kChallengeLength];
    uint8_t tag[kTagLength];
};

struct __attribute__((packed)) Status {
    Header header;
    uint8_t state;  // CameraWifiState
    int8_t rssi;
    char ssid[33];
    char ip[16];
    uint8_t challenge[kChallengeLength];
    uint8_t tag[kTagLength];
};

struct __attribute__((packed)) Credentials {
    Header header;
    char ssid[33];
    char password[65];
    uint8_t challenge[kChallengeLength];
    uint8_t tag[kTagLength];
};

struct __attribute__((packed)) Forget {
    Header header;
    uint8_t challenge[kChallengeLength];
    uint8_t tag[kTagLength];
};

struct __attribute__((packed)) OtaGrant {
    Header header;
    uint8_t token[kOtaTokenLength];
    uint8_t challenge[kChallengeLength];
    uint8_t tag[kTagLength];
};

// Parses CONFIG_SESAME_CAMLINK_KEY; false if it is not 32 hex characters.
bool LoadKey(uint8_t key[kKeyLength]);

// Fills the header and tag of a message whose last field is `tag`.
void Seal(void* message, size_t size, MessageType type, const uint8_t key[kKeyLength],
          const uint8_t sender[kMacLength]);

// Checks magic, version, the length expected for its type and the tag.
// Returns false for anything that is not an authentic link message.
bool Open(const uint8_t* data, size_t size, const uint8_t key[kKeyLength],
          const uint8_t sender[kMacLength], MessageType* type);

// Adds `mac` as an ESP-NOW peer on the station interface's current channel,
// or updates it. `lmk` null registers an unencrypted peer (broadcast only).
esp_err_t AddPeer(const uint8_t mac[kMacLength], const uint8_t* lmk);

const char* CameraWifiStateName(CameraWifiState state);

}  // namespace sesame::camlink
