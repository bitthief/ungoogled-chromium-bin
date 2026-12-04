// Copyright 2026 The ungoogled-chromium-bin Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// Standalone test of gpu_adapter_blocklist.h; no test framework:
//   g++ -std=c++20 -Wall -Wextra -Werror -o t gpu_adapter_blocklist_test.cc && ./t

#include "gpu_adapter_blocklist.h"

#include <stdio.h>

namespace {

int g_failures = 0;

#define EXPECT(cond)                                              \
  do {                                                            \
    if (!(cond)) {                                                \
      ++g_failures;                                               \
      fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    }                                                             \
  } while (0)

using gpu_adapter_blocklist::Entry;
using gpu_adapter_blocklist::Matches;
using gpu_adapter_blocklist::Parse;

void TestParse() {
  std::vector<std::string> rejected;
  std::vector<Entry> e = Parse("1002:1638,10de:*", &rejected);
  EXPECT(e.size() == 2 && rejected.empty());
  EXPECT(e[0].vendor_id == 0x1002 && e[0].device_id == 0x1638 &&
         !e[0].any_device);
  EXPECT(e[1].vendor_id == 0x10de && e[1].any_device);

  e = Parse("0x1002:0X1638; 8086\t10DE:249c\n", &rejected);
  EXPECT(e.size() == 3 && rejected.empty());
  EXPECT(e[1].vendor_id == 0x8086 && e[1].any_device);
  EXPECT(e[2].vendor_id == 0x10de && e[2].device_id == 0x249c);

  EXPECT(Parse("").empty());
  EXPECT(Parse(" ,, ;").empty());
  // A device id of 0 is a real id, not a wildcard.
  e = Parse("1414:0");
  EXPECT(e.size() == 1 && !e[0].any_device && e[0].device_id == 0);
}

void TestRejects() {
  const char* bad[] = {"*",       "*:1638",  ":1638",    "1002:",   "1002:16388",
                       "10022",   "1002:1638:1", "amd",  "0x",      "1002:0x",
                       "0:1638",  "0000",    "1002:-1",  "1002:16 38x", "1002:**",
                       "+1002",   "1002:1638*"};
  for (const char* value : bad) {
    std::vector<std::string> rejected;
    std::vector<Entry> e = Parse(value, &rejected);
    // "1002:16 38x" splits on the space: "1002:16" is valid, "38x" is not.
    if (std::string(value) == "1002:16 38x") {
      EXPECT(e.size() == 1 && rejected.size() == 1);
      continue;
    }
    if (!e.empty() || rejected.size() != 1) {
      ++g_failures;
      fprintf(stderr, "FAIL: \"%s\" was not rejected as one entry\n", value);
    }
  }
  // A bad entry never widens the list and does not hide the good ones.
  std::vector<std::string> rejected;
  std::vector<Entry> e = Parse("*,1002:1638,zz", &rejected);
  EXPECT(e.size() == 1 && rejected.size() == 2);
  EXPECT(!Matches(e, 0x10de, 0x249c));
}

void TestMatches() {
  const std::vector<Entry> e = Parse("1002:1638,10de:*");
  EXPECT(Matches(e, 0x1002, 0x1638));
  EXPECT(!Matches(e, 0x1002, 0x1639));
  EXPECT(Matches(e, 0x10de, 0x249c));
  EXPECT(Matches(e, 0x10de, 0));
  EXPECT(!Matches(e, 0x8086, 0x1638));
  EXPECT(!Matches(e, 0, 0));
  EXPECT(!Matches({}, 0x1002, 0x1638));
}

void TestEnvironment() {
  // Set before the first FromEnvironment() call in this process.
  setenv(gpu_adapter_blocklist::kEnvVar, "1002:1638", 1);
  EXPECT(gpu_adapter_blocklist::IsBlocked(0x1002, 0x1638));
  EXPECT(!gpu_adapter_blocklist::IsBlocked(0x10de, 0x249c));
  // Read once: a later change is not seen.
  setenv(gpu_adapter_blocklist::kEnvVar, "10de:*", 1);
  EXPECT(!gpu_adapter_blocklist::IsBlocked(0x10de, 0x249c));
}

}  // namespace

int main() {
  TestParse();
  TestRejects();
  TestMatches();
  TestEnvironment();
  if (g_failures) {
    fprintf(stderr, "%d failure(s)\n", g_failures);
    return 1;
  }
  printf("gpu_adapter_blocklist: all tests passed\n");
  return 0;
}
