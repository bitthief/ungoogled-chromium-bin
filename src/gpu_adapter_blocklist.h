// Copyright 2026 The ungoogled-chromium-bin Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// --gpu-adapter-blocklist: a list of PCI vendor:device ids of GPU adapters the
// browser must not create a device on.
//
// This header is self-contained standard C++ on purpose: the same file is
// copied into Chromium (gpu/config), ANGLE and Dawn by the patch set, because
// the three trees share no base library. Keep the copies identical.
//
// Syntax (switch value and environment variable):
//   entry[,entry...]      entries may also be separated by ';' or whitespace
//   entry  = vendor[:device]
//   vendor = 1-4 hex digits, an optional 0x prefix
//   device = 1-4 hex digits, an optional 0x prefix, or '*'; omitted means '*'
// Examples: "1002:1638"  "10de:*"  "0x1002:0x1638,8086"
// An entry that does not parse is ignored (and reported by Parse()); it never
// widens the list.

#ifndef GPU_ADAPTER_BLOCKLIST_H_
#define GPU_ADAPTER_BLOCKLIST_H_

#include <stdint.h>
#include <stdlib.h>

#include <string>
#include <vector>

#if defined(_WIN32)
// Declared here instead of including <windows.h>: this header is included from
// files that must not pull it in. The declaration matches processenv.h.
extern "C" __declspec(dllimport) unsigned long __stdcall
GetEnvironmentVariableA(const char* name, char* buffer, unsigned long size);
#endif

namespace gpu_adapter_blocklist {

// The environment variable the GPU process (and the browser process) export
// from the command-line switch, read by ANGLE and Dawn.
inline constexpr char kEnvVar[] = "CHROMIUM_GPU_ADAPTER_BLOCKLIST";

struct Entry {
  uint32_t vendor_id = 0;
  uint32_t device_id = 0;
  bool any_device = false;
};

namespace internal {

inline bool IsSeparator(char c) {
  return c == ',' || c == ';' || c == ' ' || c == '\t' || c == '\n' ||
         c == '\r';
}

// Parses 1-4 hex digits with an optional 0x/0X prefix.
inline bool ParseHex16(const std::string& text, uint32_t* out) {
  size_t pos = 0;
  if (text.size() >= 2 && text[0] == '0' && (text[1] == 'x' || text[1] == 'X'))
    pos = 2;
  const size_t digits = text.size() - pos;
  if (digits < 1 || digits > 4)
    return false;
  uint32_t value = 0;
  for (; pos < text.size(); ++pos) {
    const char c = text[pos];
    uint32_t nibble;
    if (c >= '0' && c <= '9')
      nibble = static_cast<uint32_t>(c - '0');
    else if (c >= 'a' && c <= 'f')
      nibble = static_cast<uint32_t>(c - 'a') + 10;
    else if (c >= 'A' && c <= 'F')
      nibble = static_cast<uint32_t>(c - 'A') + 10;
    else
      return false;
    value = (value << 4) | nibble;
  }
  *out = value;
  return true;
}

inline bool ParseEntry(const std::string& token, Entry* out) {
  const size_t colon = token.find(':');
  Entry entry;
  if (colon == std::string::npos) {
    entry.any_device = true;
    if (!ParseHex16(token, &entry.vendor_id))
      return false;
  } else {
    if (token.find(':', colon + 1) != std::string::npos)
      return false;
    if (!ParseHex16(token.substr(0, colon), &entry.vendor_id))
      return false;
    const std::string device = token.substr(colon + 1);
    if (device == "*") {
      entry.any_device = true;
    } else if (!ParseHex16(device, &entry.device_id)) {
      return false;
    }
  }
  // Vendor 0 is what an unknown adapter reports; never match it.
  if (entry.vendor_id == 0)
    return false;
  *out = entry;
  return true;
}

}  // namespace internal

// Parses |value|. Entries that do not parse are appended to |rejected| (when
// not null) and otherwise ignored.
inline std::vector<Entry> Parse(const std::string& value,
                                std::vector<std::string>* rejected = nullptr) {
  std::vector<Entry> entries;
  size_t pos = 0;
  while (pos < value.size()) {
    while (pos < value.size() && internal::IsSeparator(value[pos]))
      ++pos;
    size_t end = pos;
    while (end < value.size() && !internal::IsSeparator(value[end]))
      ++end;
    if (end > pos) {
      const std::string token = value.substr(pos, end - pos);
      Entry entry;
      if (internal::ParseEntry(token, &entry))
        entries.push_back(entry);
      else if (rejected)
        rejected->push_back(token);
    }
    pos = end;
  }
  return entries;
}

inline bool Matches(const std::vector<Entry>& entries,
                    uint32_t vendor_id,
                    uint32_t device_id) {
  for (const Entry& entry : entries) {
    if (entry.vendor_id == vendor_id &&
        (entry.any_device || entry.device_id == device_id)) {
      return true;
    }
  }
  return false;
}

// The process-wide list, read once from the environment variable. Thread-safe
// (a function-local static); the variable must be set before the first call.
inline const std::vector<Entry>& FromEnvironment() {
  static const std::vector<Entry> entries = [] {
#if defined(_WIN32)
    // The process environment block, not the C runtime's copy: each DLL with
    // a static runtime has its own getenv() snapshot.
    char buffer[1024];
    const unsigned long length =
        GetEnvironmentVariableA(kEnvVar, buffer, sizeof(buffer));
    if (length == 0 || length >= sizeof(buffer))
      return std::vector<Entry>();
    return Parse(std::string(buffer, length));
#else
    const char* value = getenv(kEnvVar);
    return value ? Parse(value) : std::vector<Entry>();
#endif
  }();
  return entries;
}

// True when the adapter with these PCI ids is on the process-wide list.
inline bool IsBlocked(uint32_t vendor_id, uint32_t device_id) {
  const std::vector<Entry>& entries = FromEnvironment();
  return !entries.empty() && Matches(entries, vendor_id, device_id);
}

}  // namespace gpu_adapter_blocklist

#endif  // GPU_ADAPTER_BLOCKLIST_H_
