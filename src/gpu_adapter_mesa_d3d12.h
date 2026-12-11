// Copyright 2026 The ungoogled-chromium-bin Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// --gpu-adapter-blocklist on Linux where OpenGL runs on Mesa's d3d12 driver
// (WSL, or a Hyper-V guest with GPU-PV: /dev/dxg and libdxcore.so).
//
// There the browser never chooses the adapter: Mesa does, inside its driver,
// from the DXCore adapter list. So the list cannot skip an adapter the way it
// does elsewhere. This header reads the same DXCore list, works out which
// adapter Mesa is going to take, and when that one is on the blocklist either
// points Mesa at an adapter that is not (MESA_D3D12_DEFAULT_ADAPTER_NAME) or,
// when every adapter is listed, makes Mesa render in software. It must run in
// the GPU process before anything loads Mesa.
//
// Self-contained standard C++ on purpose, like gpu_adapter_blocklist.h: it is
// compiled and run on its own by gpu_adapter_mesa_d3d12_test.cc. The DXCore
// interfaces are declared here (only the leading virtual functions that are
// called), because the DirectX headers are not part of a Linux Chromium
// checkout. They follow dxcore_interface.h of DirectX-Headers 1.620.

#ifndef GPU_ADAPTER_MESA_D3D12_H_
#define GPU_ADAPTER_MESA_D3D12_H_

#if defined(__linux__)

#include <dlfcn.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

#include <string>
#include <vector>

#include "gpu_adapter_blocklist.h"

// The DXCore calls below go through a function pointer from dlsym() and through
// libdxcore.so's own vtables, neither of which is part of Chromium's CFI type
// set: an official Linux build (is_cfi, cfi-icall and cfi-vcall) would trap at
// the first call. Only the function that makes those calls opts out.
#if defined(__clang__)
#define GPU_ADAPTER_MESA_D3D12_NO_CFI \
  __attribute__((no_sanitize("cfi-icall", "cfi-vcall", "cfi-nvcall")))
#else
#define GPU_ADAPTER_MESA_D3D12_NO_CFI
#endif

// The DXCore interfaces are implemented in libdxcore.so, outside the LTO unit:
// public LTO visibility keeps whole-program devirtualisation (and CFI's type
// tests) from assuming every implementation is known.
#if defined(__clang__)
#define GPU_ADAPTER_MESA_D3D12_EXTERNAL [[clang::lto_visibility_public]]
#else
#define GPU_ADAPTER_MESA_D3D12_EXTERNAL
#endif

namespace gpu_adapter_mesa_d3d12 {

// The size of the buffer Mesa reads an adapter's driver description into
// (choose_dxcore_adapter in d3d12_dxcore_screen.cpp, Mesa 26: char[256]).
inline constexpr size_t kMesaDescriptionSize = 256;

struct Adapter {
  uint32_t vendor_id = 0;
  uint32_t device_id = 0;
  bool integrated = false;
  std::string description;
};

namespace dxcore {

struct Guid {
  uint32_t data1;
  uint16_t data2;
  uint16_t data3;
  uint8_t data4[8];
};

inline constexpr Guid kIidAdapterFactory = {
    0x78ee5945, 0xc36e, 0x4b13, {0xa6, 0x69, 0x00, 0x5d, 0xd1, 0x1c, 0x0f, 0x06}};
inline constexpr Guid kIidAdapterList = {
    0x526c7776, 0x40e9, 0x459b, {0xb7, 0x11, 0xf3, 0x2a, 0xd7, 0x6d, 0xfc, 0x28}};
inline constexpr Guid kIidAdapter = {
    0xf0db4c7f, 0xfe5a, 0x42a2, {0xbd, 0x62, 0xf2, 0xa6, 0xcf, 0x6f, 0xc8, 0x3e}};
// The list Mesa's d3d12 driver asks for.
inline constexpr Guid kAttributeD3D12Graphics = {
    0x0c9ece4d, 0x2f6e, 0x4f01, {0x8c, 0x96, 0xe8, 0x9e, 0x33, 0x1b, 0x47, 0xb1}};

// DXCoreAdapterProperty
inline constexpr uint32_t kPropertyDriverDescription = 2;
inline constexpr uint32_t kPropertyHardwareId = 3;
inline constexpr uint32_t kPropertyIsIntegrated = 12;

struct HardwareId {
  uint32_t vendor_id;
  uint32_t device_id;
  uint32_t subsys_id;
  uint32_t revision;
};

struct GPU_ADAPTER_MESA_D3D12_EXTERNAL Unknown {
  virtual int32_t QueryInterface(const Guid& iid, void** object) = 0;
  virtual uint32_t AddRef() = 0;
  virtual uint32_t Release() = 0;

 protected:
  // Released, never deleted; not part of the interface's virtual table.
  ~Unknown() = default;
};

struct GPU_ADAPTER_MESA_D3D12_EXTERNAL AdapterInterface : Unknown {
  virtual bool IsValid() = 0;
  virtual bool IsAttributeSupported(const Guid& attribute) = 0;
  virtual bool IsPropertySupported(uint32_t property) = 0;
  virtual int32_t GetProperty(uint32_t property, size_t size, void* data) = 0;
  virtual int32_t GetPropertySize(uint32_t property, size_t* size) = 0;
  // Further functions exist and are not called.

 protected:
  ~AdapterInterface() = default;
};

struct GPU_ADAPTER_MESA_D3D12_EXTERNAL AdapterListInterface : Unknown {
  virtual int32_t GetAdapter(uint32_t index, const Guid& iid, void** adapter) = 0;
  virtual uint32_t GetAdapterCount() = 0;
  // Further functions exist and are not called.

 protected:
  ~AdapterListInterface() = default;
};

struct GPU_ADAPTER_MESA_D3D12_EXTERNAL AdapterFactoryInterface : Unknown {
  virtual int32_t CreateAdapterList(uint32_t attribute_count,
                                    const Guid* attributes,
                                    const Guid& iid,
                                    void** list) = 0;
  // Further functions exist and are not called.

 protected:
  ~AdapterFactoryInterface() = default;
};

using CreateAdapterFactoryFunction = int32_t (*)(const Guid& iid, void** factory);

}  // namespace dxcore

// The adapters Mesa's d3d12 driver chooses from, in its order. Empty when this
// is not a DXCore system (no libdxcore.so, or it lists nothing).
GPU_ADAPTER_MESA_D3D12_NO_CFI inline std::vector<Adapter> EnumerateAdapters() {
  std::vector<Adapter> adapters;
  // The name Mesa loads. Never closed: Mesa loads it again right after.
  void* library = dlopen("libdxcore.so", RTLD_NOW | RTLD_LOCAL);
  if (!library)
    return adapters;
  auto create = reinterpret_cast<dxcore::CreateAdapterFactoryFunction>(
      dlsym(library, "DXCoreCreateAdapterFactory"));
  if (!create)
    return adapters;

  dxcore::AdapterFactoryInterface* factory = nullptr;
  if (create(dxcore::kIidAdapterFactory, reinterpret_cast<void**>(&factory)) < 0 ||
      !factory) {
    return adapters;
  }
  dxcore::AdapterListInterface* list = nullptr;
  if (factory->CreateAdapterList(1, &dxcore::kAttributeD3D12Graphics,
                                 dxcore::kIidAdapterList,
                                 reinterpret_cast<void**>(&list)) >= 0 &&
      list) {
    const uint32_t count = list->GetAdapterCount();
    for (uint32_t i = 0; i < count; ++i) {
      dxcore::AdapterInterface* adapter = nullptr;
      if (list->GetAdapter(i, dxcore::kIidAdapter,
                           reinterpret_cast<void**>(&adapter)) < 0 ||
          !adapter) {
        // Keep the index: Mesa's fallback takes the adapter at index 0.
        adapters.emplace_back();
        continue;
      }
      Adapter entry;
      dxcore::HardwareId id = {};
      if (adapter->GetProperty(dxcore::kPropertyHardwareId, sizeof(id), &id) >= 0) {
        entry.vendor_id = id.vendor_id;
        entry.device_id = id.device_id;
      }
      bool integrated = false;
      if (adapter->GetProperty(dxcore::kPropertyIsIntegrated, sizeof(integrated),
                               &integrated) >= 0) {
        entry.integrated = integrated;
      }
      // A description longer than Mesa's buffer is one Mesa cannot read, so it
      // stays empty here too: never a name to select.
      size_t size = 0;
      if (adapter->GetPropertySize(dxcore::kPropertyDriverDescription, &size) >= 0 &&
          size > 0 && size <= kMesaDescriptionSize) {
        std::string text(size, '\0');
        if (adapter->GetProperty(dxcore::kPropertyDriverDescription, size,
                                 text.data()) >= 0) {
          entry.description = text.c_str();  // up to the terminator
        }
      }
      adapter->Release();
      adapters.push_back(entry);
    }
    list->Release();
  }
  factory->Release();
  return adapters;
}

inline constexpr size_t kNoAdapter = static_cast<size_t>(-1);

// strcasestr() for ASCII (a GNU extension, so not used): an empty |needle| is
// contained in everything.
inline bool ContainsIgnoringCase(const std::string& text, const char* needle) {
  auto lower = [](char c) {
    return (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
  };
  const std::string pattern(needle);
  if (pattern.empty())
    return true;
  if (pattern.size() > text.size())
    return false;
  for (size_t start = 0; start + pattern.size() <= text.size(); ++start) {
    size_t i = 0;
    while (i < pattern.size() && lower(text[start + i]) == lower(pattern[i]))
      ++i;
    if (i == pattern.size())
      return true;
  }
  return false;
}

// The index of the adapter Mesa's d3d12 driver takes (choose_dxcore_adapter in
// d3d12_dxcore_screen.cpp, Mesa 26): the first whose description contains
// |adapter_name|, ignoring case (an adapter whose description could not be read
// is skipped, as Mesa skips it; so an empty name takes the first readable one);
// without a name or a match the first integrated adapter; else the first.
inline size_t PredictMesaChoice(const std::vector<Adapter>& adapters,
                                const char* adapter_name) {
  if (adapter_name) {
    for (size_t i = 0; i < adapters.size(); ++i) {
      if (!adapters[i].description.empty() &&
          ContainsIgnoringCase(adapters[i].description, adapter_name))
        return i;
    }
  }
  for (size_t i = 0; i < adapters.size(); ++i) {
    if (adapters[i].integrated)
      return i;
  }
  return adapters.empty() ? kNoAdapter : 0;
}

struct Decision {
  enum class Action {
    kNone,      // Mesa's own choice is not on the list (or there is no list)
    kSelect,    // set MESA_D3D12_DEFAULT_ADAPTER_NAME to |adapter_name|
    kSoftware,  // no adapter may be used: software rendering
  };
  Action action = Action::kNone;
  std::string adapter_name;
  // The adapter Mesa would have taken, when the action is not kNone.
  Adapter blocked;
};

inline Decision Decide(const std::vector<Adapter>& adapters,
                       const std::vector<gpu_adapter_blocklist::Entry>& entries,
                       const char* current_adapter_name) {
  Decision decision;
  if (entries.empty())
    return decision;
  const size_t choice = PredictMesaChoice(adapters, current_adapter_name);
  if (choice == kNoAdapter)
    return decision;
  auto blocked = [&](const Adapter& adapter) {
    return gpu_adapter_blocklist::Matches(entries, adapter.vendor_id,
                                          adapter.device_id);
  };
  if (!blocked(adapters[choice]))
    return decision;
  decision.blocked = adapters[choice];
  // The first adapter that is not listed and that its own description selects
  // (a description contained in an earlier adapter's would select that one).
  for (size_t i = 0; i < adapters.size(); ++i) {
    const Adapter& adapter = adapters[i];
    if (blocked(adapter) || adapter.description.empty() ||
        (adapter.vendor_id == 0 && adapter.device_id == 0)) {
      continue;
    }
    if (PredictMesaChoice(adapters, adapter.description.c_str()) == i) {
      decision.action = Decision::Action::kSelect;
      decision.adapter_name = adapter.description;
      return decision;
    }
  }
  decision.action = Decision::Action::kSoftware;
  return decision;
}

// |text| with every byte below 0x20 or equal to 0x7f shown as '?': a driver
// description is the driver's text, logged as it is otherwise.
inline std::string Printable(const std::string& text) {
  std::string out(text);
  for (char& c : out) {
    if (static_cast<unsigned char>(c) < 0x20 || c == 0x7f)
      c = '?';
  }
  return out;
}

// The environment |decision| asks for: MESA_D3D12_DEFAULT_ADAPTER_NAME for
// kSelect, GALLIUM_DRIVER and LIBGL_ALWAYS_SOFTWARE for kSoftware, nothing for
// kNone.
inline void SetEnvironmentFor(const Decision& decision) {
  switch (decision.action) {
    case Decision::Action::kNone:
      break;
    case Decision::Action::kSelect:
      setenv("MESA_D3D12_DEFAULT_ADAPTER_NAME", decision.adapter_name.c_str(), 1);
      break;
    case Decision::Action::kSoftware:
      // Mesa treats d3d12 as one of its software-path drivers, so
      // LIBGL_ALWAYS_SOFTWARE alone does not exclude it. GALLIUM_DRIVER is
      // process-wide: a GPU of its own in the same guest (DDA) renders in
      // software too. Only when every DXCore adapter is on the list.
      setenv("GALLIUM_DRIVER", "llvmpipe", 1);
      setenv("LIBGL_ALWAYS_SOFTWARE", "1", 1);
      break;
  }
}

// Applies the process-wide list (gpu_adapter_blocklist::FromEnvironment()) to
// Mesa's d3d12 adapter choice by changing this process's environment. Call it
// once, in the GPU process, before Mesa is loaded: content/gpu/gpu_main.cc calls
// it right after 0001's EnsureGpuAdapterBlocklistEnvironment(), at the top of
// GpuMain, before it creates its ChildProcess, thread pool and GpuInit. The
// GPU's own threads are not started yet; a thread the content layer started
// earlier (a HangWatcher, for one) may already run, and a getenv() there racing
// this setenv() is the residual risk - the same one 0001 takes at the same
// point. With --in-process-gpu the GPU runs in the browser process, GpuMain is
// not reached and Mesa is not steered. Returns what was done, for the caller's
// log.
inline Decision ApplyToEnvironment() {
  const std::vector<gpu_adapter_blocklist::Entry>& entries =
      gpu_adapter_blocklist::FromEnvironment();
  if (entries.empty())
    return Decision();
  const Decision decision = Decide(
      EnumerateAdapters(), entries, getenv("MESA_D3D12_DEFAULT_ADAPTER_NAME"));
  SetEnvironmentFor(decision);
  return decision;
}

}  // namespace gpu_adapter_mesa_d3d12

#endif  // defined(__linux__)

#endif  // GPU_ADAPTER_MESA_D3D12_H_
