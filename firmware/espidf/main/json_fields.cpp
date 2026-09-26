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
    if (cursor == nullptr || *cursor++ != '\"') return false;
    size_t written = 0;
    while (*cursor != '\0' && *cursor != '\"') {
        // Commands are identifiers; reject escapes and control characters instead of
        // implementing a general-purpose JSON decoder here.
        if (*cursor == '\\' || static_cast<unsigned char>(*cursor) < 0x20 ||
            written + 1 >= output_size) return false;
        output[written++] = *cursor++;
    }
    if (*cursor != '\"') return false;
    output[written] = '\0';
    return written > 0;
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

}  // namespace sesame
