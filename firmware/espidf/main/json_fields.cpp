#include "json_fields.hpp"

#include <cstdio>
#include <cstring>

namespace sesame {
namespace {

const char* SkipSpace(const char* cursor) {
    while (*cursor == ' ' || *cursor == '\t' || *cursor == '\r' || *cursor == '\n') ++cursor;
    return cursor;
}

// Returns the first character of the value for `key`, or nullptr.
const char* FindValue(const char* json, const char* key) {
    if (json == nullptr || key == nullptr) return nullptr;
    char pattern[48];
    if (snprintf(pattern, sizeof(pattern), "\"%s\"", key) >= static_cast<int>(sizeof(pattern))) {
        return nullptr;
    }
    const char* cursor = strstr(json, pattern);
    if (cursor == nullptr) return nullptr;
    cursor = SkipSpace(cursor + strlen(pattern));
    if (*cursor++ != ':') return nullptr;
    return SkipSpace(cursor);
}

}  // namespace

bool ExtractJsonString(const char* json, const char* key, char* output, size_t output_size) {
    if (output == nullptr || output_size == 0) return false;
    const char* cursor = FindValue(json, key);
    if (cursor == nullptr || *cursor++ != '"') return false;
    size_t written = 0;
    auto put = [&](uint8_t byte) {
        if (written + 1 >= output_size) return false;
        output[written++] = static_cast<char>(byte);
        return true;
    };
    auto hex4 = [&](uint32_t* value) {
        *value = 0;
        for (int i = 0; i < 4; ++i) {
            const char c = *cursor++;
            *value <<= 4;
            if (c >= '0' && c <= '9') *value |= c - '0';
            else if (c >= 'a' && c <= 'f') *value |= c - 'a' + 10;
            else if (c >= 'A' && c <= 'F') *value |= c - 'A' + 10;
            else return false;
        }
        return true;
    };
    while (*cursor != '"') {
        const unsigned char c = static_cast<unsigned char>(*cursor++);
        if (c == '\0' || c < 0x20) return false;
        if (c != '\\') {
            if (!put(c)) return false;
            continue;
        }
        const char escape = *cursor++;
        uint32_t code = 0;
        switch (escape) {
            case '"': code = '"'; break;
            case '\\': code = '\\'; break;
            case '/': code = '/'; break;
            case 'b': code = '\b'; break;
            case 'f': code = '\f'; break;
            case 'n': code = '\n'; break;
            case 'r': code = '\r'; break;
            case 't': code = '\t'; break;
            case 'u': {
                if (!hex4(&code)) return false;
                if (code >= 0xd800 && code <= 0xdbff) {
                    uint32_t low = 0;
                    if (cursor[0] != '\\' || cursor[1] != 'u') return false;
                    cursor += 2;
                    if (!hex4(&low) || low < 0xdc00 || low > 0xdfff) return false;
                    code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
                } else if (code >= 0xdc00 && code <= 0xdfff) {
                    return false;
                }
                break;
            }
            default:
                return false;
        }
        if (code == 0) return false;
        // UTF-8 encode.
        bool ok;
        if (code < 0x80) {
            ok = put(code);
        } else if (code < 0x800) {
            ok = put(0xc0 | (code >> 6)) && put(0x80 | (code & 0x3f));
        } else if (code < 0x10000) {
            ok = put(0xe0 | (code >> 12)) && put(0x80 | ((code >> 6) & 0x3f)) &&
                 put(0x80 | (code & 0x3f));
        } else {
            ok = put(0xf0 | (code >> 18)) && put(0x80 | ((code >> 12) & 0x3f)) &&
                 put(0x80 | ((code >> 6) & 0x3f)) && put(0x80 | (code & 0x3f));
        }
        if (!ok) return false;
    }
    output[written] = '\0';
    return written > 0;
}

bool EscapeJsonString(const char* text, char* output, size_t output_size) {
    if (text == nullptr || output == nullptr || output_size == 0) return false;
    size_t written = 0;
    for (const unsigned char* c = reinterpret_cast<const unsigned char*>(text); *c; ++c) {
        char escaped[7];
        size_t length = 0;
        if (*c == '"' || *c == '\\') {
            escaped[0] = '\\';
            escaped[1] = static_cast<char>(*c);
            length = 2;
        } else if (*c < 0x20) {
            length = static_cast<size_t>(snprintf(escaped, sizeof(escaped), "\\u%04x", *c));
        } else {
            escaped[0] = static_cast<char>(*c);
            length = 1;
        }
        if (written + length >= output_size) return false;
        memcpy(output + written, escaped, length);
        written += length;
    }
    output[written] = '\0';
    return true;
}

bool ExtractJsonUint(const char* json, const char* key, uint32_t* output) {
    if (output == nullptr) return false;
    const char* cursor = FindValue(json, key);
    if (cursor == nullptr || *cursor < '0' || *cursor > '9') return false;
    uint64_t value = 0;
    while (*cursor >= '0' && *cursor <= '9') {
        value = value * 10 + static_cast<uint64_t>(*cursor++ - '0');
        if (value > UINT32_MAX) return false;
    }
    *output = static_cast<uint32_t>(value);
    return true;
}

bool ExtractJsonInt(const char* json, const char* key, int32_t* output) {
    if (output == nullptr) return false;
    const char* cursor = FindValue(json, key);
    if (cursor == nullptr) return false;
    const bool negative = *cursor == '-';
    if (negative) ++cursor;
    if (*cursor < '0' || *cursor > '9') return false;
    int32_t value = 0;
    while (*cursor >= '0' && *cursor <= '9') {
        value = value * 10 + (*cursor++ - '0');
        if (value > 1000000) return false;
    }
    *output = negative ? -value : value;
    return true;
}

}  // namespace sesame
