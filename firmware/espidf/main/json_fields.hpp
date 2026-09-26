#pragma once

#include <cstddef>
#include <cstdint>

namespace sesame {

// Minimal field extractors for the small, flat JSON objects used by the HTTP
// and BLE control protocols. Values must be plain identifiers (no escapes).
bool ExtractJsonString(const char* json, const char* key, char* output, size_t output_size);
bool ExtractJsonUint(const char* json, const char* key, uint32_t* output);

}  // namespace sesame
