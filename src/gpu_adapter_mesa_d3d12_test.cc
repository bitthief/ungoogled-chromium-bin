// Copyright 2026 The ungoogled-chromium-bin Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// Standalone test of gpu_adapter_mesa_d3d12.h; no test framework:
//   g++ -std=c++20 -Wall -Wextra -Werror -o t gpu_adapter_mesa_d3d12_test.cc && ./t
// Under clang's CFI and whole-program vtables, as an official Chromium build:
//   clang++ -std=c++20 -O2 -flto -fvisibility=hidden -fwhole-program-vtables
//     -fsanitize=cfi-icall,cfi-vcall,cfi-nvcall -fno-sanitize-trap=all
//     -fuse-ld=lld -o t gpu_adapter_mesa_d3d12_test.cc && ./t   (one line)
// With an argument it prints this machine's DXCore adapters and what a list
// would do: ./t list   or   ./t 10de:*

#include "gpu_adapter_mesa_d3d12.h"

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

using gpu_adapter_blocklist::Parse;
using gpu_adapter_mesa_d3d12::Adapter;
using gpu_adapter_mesa_d3d12::ApplyToEnvironment;
using gpu_adapter_mesa_d3d12::Decide;
using gpu_adapter_mesa_d3d12::Decision;
using gpu_adapter_mesa_d3d12::EnumerateAdapters;
using gpu_adapter_mesa_d3d12::kNoAdapter;
using gpu_adapter_mesa_d3d12::PredictMesaChoice;
using gpu_adapter_mesa_d3d12::Printable;
using gpu_adapter_mesa_d3d12::SetEnvironmentFor;

Adapter Make(uint32_t vendor, uint32_t device, bool integrated, const char* name) {
  Adapter adapter;
  adapter.vendor_id = vendor;
  adapter.device_id = device;
  adapter.integrated = integrated;
  adapter.description = name;
  return adapter;
}

const Adapter kNvidia = Make(0x10de, 0x249c, false, "NVIDIA GeForce RTX 3080 Laptop GPU");
const Adapter kAmd = Make(0x1002, 0x1638, true, "AMD Radeon(TM) Graphics");
const Adapter kBasic = Make(0x1414, 0x008c, false, "Microsoft Basic Render Driver");

void TestPredict() {
  const std::vector<Adapter> none;
  EXPECT(PredictMesaChoice(none, nullptr) == kNoAdapter);
  EXPECT(PredictMesaChoice(none, "NVIDIA") == kNoAdapter);

  const std::vector<Adapter> two = {kNvidia, kAmd};
  EXPECT(PredictMesaChoice(two, nullptr) == 1);        // the integrated one
  EXPECT(PredictMesaChoice(two, "NVIDIA") == 0);
  EXPECT(PredictMesaChoice(two, "nvidia") == 0);       // case is ignored
  EXPECT(PredictMesaChoice(two, "Radeon") == 1);
  EXPECT(PredictMesaChoice(two, "Intel") == 1);        // no match: integrated
  const std::vector<Adapter> discrete = {kNvidia, kBasic};
  EXPECT(PredictMesaChoice(discrete, nullptr) == 0);   // no integrated: first
  EXPECT(PredictMesaChoice(discrete, "Intel") == 0);
  EXPECT(PredictMesaChoice(discrete, "") == 0);        // as strcasestr does
  EXPECT(PredictMesaChoice(discrete, "render DRIVER") == 1);
  EXPECT(PredictMesaChoice(discrete, "Render Driver 2") == 0);
}

void TestDecide() {
  const std::vector<Adapter> two = {kNvidia, kAmd};

  // No list, or Mesa's choice is not on it: nothing changes.
  EXPECT(Decide(two, Parse(""), "NVIDIA").action == Decision::Action::kNone);
  EXPECT(Decide(two, Parse("1002:*"), "NVIDIA").action == Decision::Action::kNone);
  EXPECT(Decide(two, Parse("10de"), nullptr).action == Decision::Action::kNone);
  EXPECT(Decide(two, Parse("10de:1234"), "NVIDIA").action == Decision::Action::kNone);
  EXPECT(Decide({}, Parse("10de"), "NVIDIA").action == Decision::Action::kNone);

  // Mesa's choice is listed: the other adapter is selected by its description.
  Decision d = Decide(two, Parse("10de:*"), "NVIDIA");
  EXPECT(d.action == Decision::Action::kSelect);
  EXPECT(d.adapter_name == kAmd.description);
  EXPECT(d.blocked.vendor_id == 0x10de);
  d = Decide(two, Parse("1002:1638"), nullptr);  // the integrated default
  EXPECT(d.action == Decision::Action::kSelect);
  EXPECT(d.adapter_name == kNvidia.description);
  // What is selected is what Mesa then takes.
  EXPECT(PredictMesaChoice(two, d.adapter_name.c_str()) == 0);

  // Every adapter is listed: software.
  d = Decide(two, Parse("10de,1002"), "NVIDIA");
  EXPECT(d.action == Decision::Action::kSoftware);
  const std::vector<Adapter> one = {kNvidia};
  EXPECT(Decide(one, Parse("10de:249c"), nullptr).action ==
         Decision::Action::kSoftware);
  EXPECT(Decide(one, Parse("10de:249c"), "NVIDIA").action ==
         Decision::Action::kSoftware);

  // A listed adapter first, the software adapter after it: that one is taken.
  const std::vector<Adapter> with_basic = {kNvidia, kBasic};
  d = Decide(with_basic, Parse("10de"), nullptr);
  EXPECT(d.action == Decision::Action::kSelect);
  EXPECT(d.adapter_name == kBasic.description);

  // Two adapters with the same description, the first listed: the description
  // would select the listed one, so it is software, not a wrong pick.
  const std::vector<Adapter> twins = {
      Make(0x10de, 0x249c, false, "NVIDIA GeForce"),
      Make(0x10de, 0x2204, false, "NVIDIA GeForce")};
  EXPECT(Decide(twins, Parse("10de:249c"), nullptr).action ==
         Decision::Action::kSoftware);
  // The second listed, the first chosen by Mesa: nothing to do.
  EXPECT(Decide(twins, Parse("10de:2204"), nullptr).action ==
         Decision::Action::kNone);

  // A description contained in an earlier, listed adapter's is not usable; the
  // next free adapter is.
  const std::vector<Adapter> nested = {
      Make(0x10de, 0x249c, false, "NVIDIA GeForce RTX 3080 Laptop GPU"),
      Make(0x10de, 0x2204, false, "NVIDIA GeForce RTX 3080"), kAmd};
  d = Decide(nested, Parse("10de:249c"), "Laptop");
  EXPECT(d.action == Decision::Action::kSelect);
  EXPECT(d.adapter_name == kAmd.description);

  // An adapter without ids or without a description is never selected.
  const std::vector<Adapter> unknown = {kNvidia, Adapter(),
                                        Make(0x1002, 0x1638, false, "")};
  EXPECT(Decide(unknown, Parse("10de"), nullptr).action ==
         Decision::Action::kSoftware);
}

int PrintMachine(const char* list) {
  const std::vector<Adapter> adapters = gpu_adapter_mesa_d3d12::EnumerateAdapters();
  printf("%zu DXCore adapter(s)\n", adapters.size());
  for (const Adapter& adapter : adapters) {
    printf("  %04x:%04x %s%s\n", adapter.vendor_id, adapter.device_id,
           adapter.description.c_str(), adapter.integrated ? " (integrated)" : "");
  }
  const char* name = getenv("MESA_D3D12_DEFAULT_ADAPTER_NAME");
  const size_t choice = PredictMesaChoice(adapters, name);
  printf("MESA_D3D12_DEFAULT_ADAPTER_NAME=%s -> Mesa takes %s\n",
         name ? name : "(unset)",
         choice == kNoAdapter ? "nothing" : adapters[choice].description.c_str());
  if (std::string(list) == "list")
    return 0;
  const Decision d = Decide(adapters, Parse(list), name);
  switch (d.action) {
    case Decision::Action::kNone:
      printf("%s: nothing to do\n", list);
      break;
    case Decision::Action::kSelect:
      printf("%s: select \"%s\"\n", list, d.adapter_name.c_str());
      break;
    case Decision::Action::kSoftware:
      printf("%s: software rendering\n", list);
      break;
  }
  return 0;
}

void TestEmptyDescription() {
  // An adapter whose description could not be read: Mesa skips it for a name,
  // so an empty name takes the first readable one.
  std::vector<Adapter> v = {{0x10de, 0x249c, false, ""},
                            {0x1002, 0x1638, true, "AMD Radeon(TM) Graphics"}};
  EXPECT(PredictMesaChoice(v, "") == 1);
  EXPECT(PredictMesaChoice(v, "NVIDIA") == 1);  // no readable match: integrated
}

void TestSetEnvironmentFor() {
  unsetenv("MESA_D3D12_DEFAULT_ADAPTER_NAME");
  unsetenv("GALLIUM_DRIVER");
  unsetenv("LIBGL_ALWAYS_SOFTWARE");
  Decision d;
  SetEnvironmentFor(d);
  EXPECT(getenv("MESA_D3D12_DEFAULT_ADAPTER_NAME") == nullptr);
  EXPECT(getenv("GALLIUM_DRIVER") == nullptr);
  d.action = Decision::Action::kSelect;
  d.adapter_name = "NVIDIA GeForce RTX 3080 Laptop GPU";
  SetEnvironmentFor(d);
  const char* name = getenv("MESA_D3D12_DEFAULT_ADAPTER_NAME");
  EXPECT(name && std::string(name) == d.adapter_name);
  EXPECT(getenv("GALLIUM_DRIVER") == nullptr);
  unsetenv("MESA_D3D12_DEFAULT_ADAPTER_NAME");
  d.action = Decision::Action::kSoftware;
  SetEnvironmentFor(d);
  const char* driver = getenv("GALLIUM_DRIVER");
  const char* software = getenv("LIBGL_ALWAYS_SOFTWARE");
  EXPECT(driver && std::string(driver) == "llvmpipe");
  EXPECT(software && std::string(software) == "1");
  EXPECT(getenv("MESA_D3D12_DEFAULT_ADAPTER_NAME") == nullptr);
  unsetenv("GALLIUM_DRIVER");
  unsetenv("LIBGL_ALWAYS_SOFTWARE");
}

void TestPrintable() {
  EXPECT(Printable("NVIDIA GeForce") == "NVIDIA GeForce");
  EXPECT(Printable(std::string("a\nb\x1b[1m\x7f", 8)) == "a?b?[1m?");
  EXPECT(Printable("") == "");
}

// ApplyToEnvironment end to end, on whatever DXCore this machine has (none is
// fine): a list that names no real adapter changes nothing, and the result is
// Decide()'s on the same enumeration. The list is read once per process, so
// this runs before anything else reads it.
void TestApplyToEnvironment() {
  setenv(gpu_adapter_blocklist::kEnvVar, "ffff:fffe", 1);
  unsetenv("MESA_D3D12_DEFAULT_ADAPTER_NAME");
  unsetenv("GALLIUM_DRIVER");
  unsetenv("LIBGL_ALWAYS_SOFTWARE");
  const Decision expected =
      Decide(EnumerateAdapters(), Parse("ffff:fffe"), nullptr);
  const Decision d = ApplyToEnvironment();
  EXPECT(expected.action == Decision::Action::kNone);
  EXPECT(d.action == Decision::Action::kNone);
  EXPECT(getenv("MESA_D3D12_DEFAULT_ADAPTER_NAME") == nullptr);
  EXPECT(getenv("GALLIUM_DRIVER") == nullptr);
  EXPECT(getenv("LIBGL_ALWAYS_SOFTWARE") == nullptr);
}

}  // namespace

int main(int argc, char** argv) {
  if (argc > 1)
    return PrintMachine(argv[1]);
  TestApplyToEnvironment();
  TestPredict();
  TestDecide();
  TestPrintable();
  TestEmptyDescription();
  TestSetEnvironmentFor();
  if (g_failures) {
    fprintf(stderr, "%d failure(s)\n", g_failures);
    return 1;
  }
  printf("ok\n");
  return 0;
}
