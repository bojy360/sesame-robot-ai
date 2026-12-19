#include "camlink_protocol.hpp"

#include <cstring>

#include "sdkconfig.h"

extern "C" {
#include "esp_now.h"
#include "psa/crypto.h"
}

namespace sesame::camlink {
namespace {

constexpr uint8_t kMagic[2] = {'S', 'C'};

size_t ExpectedSize(MessageType type) {
    switch (type) {
        case MessageType::Hello: return sizeof(Hello);
        case MessageType::HelloAck: return sizeof(HelloAck);
        case MessageType::Status: return sizeof(Status);
        case MessageType::Credentials: return sizeof(Credentials);
        case MessageType::Forget: return sizeof(Forget);
        case MessageType::OtaGrant: return sizeof(OtaGrant);
    }
    return 0;
}

int HexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// HMAC-SHA256(key, sender || message without its tag), truncated. Built on
// psa_hash_compute (RFC 2104) because mbedtls 4 no longer exposes HMAC
// helpers and a PSA MAC would need a key slot per call.
bool ComputeTag(const uint8_t* message, size_t size, const uint8_t key[kKeyLength],
                const uint8_t sender[kMacLength], uint8_t tag[kTagLength]) {
    constexpr size_t kBlock = 64;
    constexpr size_t kDigest = 32;
    if (psa_crypto_init() != PSA_SUCCESS) return false;
    const size_t body = size - kTagLength;
    // inner = (K ^ ipad) || sender || body; outer = (K ^ opad) || H(inner)
    uint8_t inner[kBlock + kMacLength + sizeof(Credentials)];
    uint8_t outer[kBlock + kDigest];
    if (body > sizeof(Credentials)) return false;
    memset(inner, 0x36, kBlock);
    memset(outer, 0x5c, kBlock);
    for (size_t i = 0; i < kKeyLength; ++i) {
        inner[i] ^= key[i];
        outer[i] ^= key[i];
    }
    memcpy(inner + kBlock, sender, kMacLength);
    memcpy(inner + kBlock + kMacLength, message, body);
    size_t length = 0;
    bool ok = psa_hash_compute(PSA_ALG_SHA_256, inner, kBlock + kMacLength + body,
                               outer + kBlock, kDigest, &length) == PSA_SUCCESS;
    uint8_t digest[kDigest];
    ok = ok && psa_hash_compute(PSA_ALG_SHA_256, outer, sizeof(outer), digest, sizeof(digest),
                                &length) == PSA_SUCCESS;
    memcpy(tag, digest, kTagLength);
    memset(inner, 0, sizeof(inner));  // may hold a Wi-Fi password
    return ok;
}

}  // namespace

bool LoadKey(uint8_t key[kKeyLength]) {
    const char* text = CONFIG_SESAME_CAMLINK_KEY;
    if (strlen(text) != kKeyLength * 2) return false;
    for (size_t i = 0; i < kKeyLength; ++i) {
        const int high = HexValue(text[2 * i]);
        const int low = HexValue(text[2 * i + 1]);
        if (high < 0 || low < 0) return false;
        key[i] = static_cast<uint8_t>(high << 4 | low);
    }
    return true;
}

void Seal(void* message, size_t size, MessageType type, const uint8_t key[kKeyLength],
          const uint8_t sender[kMacLength]) {
    auto* bytes = static_cast<uint8_t*>(message);
    auto* header = static_cast<Header*>(message);
    memcpy(header->magic, kMagic, sizeof(kMagic));
    header->version = kVersion;
    header->type = static_cast<uint8_t>(type);
    uint8_t* tag = bytes + size - kTagLength;
    if (!ComputeTag(bytes, size, key, sender, tag)) memset(tag, 0, kTagLength);
}

bool Open(const uint8_t* data, size_t size, const uint8_t key[kKeyLength],
          const uint8_t sender[kMacLength], MessageType* type) {
    if (size < sizeof(Header)) return false;
    const auto* header = reinterpret_cast<const Header*>(data);
    if (memcmp(header->magic, kMagic, sizeof(kMagic)) != 0 || header->version != kVersion) {
        return false;
    }
    const auto received_type = static_cast<MessageType>(header->type);
    if (ExpectedSize(received_type) == 0 || ExpectedSize(received_type) != size) return false;
    uint8_t expected[kTagLength];
    if (!ComputeTag(data, size, key, sender, expected)) return false;
    uint8_t difference = 0;
    for (size_t i = 0; i < kTagLength; ++i) difference |= expected[i] ^ data[size - kTagLength + i];
    if (difference != 0) return false;
    *type = received_type;
    return true;
}

esp_err_t AddPeer(const uint8_t mac[kMacLength], const uint8_t* lmk) {
    esp_now_peer_info_t peer = {};
    memcpy(peer.peer_addr, mac, kMacLength);
    peer.channel = 0;  // follow the station's current channel
    peer.ifidx = WIFI_IF_STA;
    peer.encrypt = lmk != nullptr;
    if (lmk != nullptr) memcpy(peer.lmk, lmk, kKeyLength);
    return esp_now_is_peer_exist(mac) ? esp_now_mod_peer(&peer) : esp_now_add_peer(&peer);
}

const char* CameraWifiStateName(CameraWifiState state) {
    switch (state) {
        case CameraWifiState::Unconfigured: return "unconfigured";
        case CameraWifiState::Connecting: return "connecting";
        case CameraWifiState::Connected: return "connected";
        case CameraWifiState::Failed: return "failed";
    }
    return "unknown";
}

}  // namespace sesame::camlink
