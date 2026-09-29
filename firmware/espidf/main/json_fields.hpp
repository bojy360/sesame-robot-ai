#pragma once

#include <cstddef>
#include <cstdint>

namespace sesame {

// Minimal field extractors for the small, flat JSON objects used by the HTTP
// and BLE protocols. String values may use JSON escapes (decoded to UTF-8);
// strings containing NUL are rejected.
bool ExtractJsonString(const char* json, const char* key, char* output, size_t output_size);
bool ExtractJsonUint(const char* json, const char* key, uint32_t* output);
// Integer in -1000000..1000000, with an optional leading '-'.
bool ExtractJsonInt(const char* json, const char* key, int32_t* output);

// Writes `text` as JSON string content (without quotes), escaping quotes,
// backslashes and control characters. Returns false if it does not fit.
bool EscapeJsonString(const char* text, char* output, size_t output_size);

}  // namespace sesame
