# `--gpu-adapter-blocklist`

A start parameter that names GPU adapters the browser must not create a device
on. It is the opposite of `--ignore-gpu-blocklist`: nothing is detected, the
list is yours.

```
chrome --gpu-adapter-blocklist=1002:1638
chrome --gpu-adapter-blocklist=1002:1638,10de:*
```

## Syntax

`entry[,entry...]`, where an entry is `vendor[:device]`:

- `vendor` and `device` are PCI ids in hexadecimal, one to four digits, with an
  optional `0x` prefix;
- `device` may be `*`; leaving it out means the same (every device of that
  vendor);
- entries may also be separated by `;` or whitespace.

An entry that does not parse is ignored with a warning; it never widens the
list. Vendor `0` is never matched.

The ids are the ones `chrome://gpu` shows (`VENDOR= 0x1002, DEVICE=0x1638`),
`lspci -nn` on Linux, or the hardware ids in Device Manager on Windows
(`PCI\VEN_1002&DEV_1638`).

## What it does

Wherever the browser enumerates adapters to pick one or to create a device, an
adapter on the list is skipped and one warning is logged
(`--enable-logging=stderr` shows them). The adapter is not recorded in the GPU
info, so it is not the primary GPU, not a secondary GPU, and not offered as the
high-performance or low-power choice.

The list is given once, to the browser. It reaches the GPU process on its
command line and every child process, ANGLE and Dawn through the environment
variable `CHROMIUM_GPU_ADAPTER_BLOCKLIST`. Setting that variable yourself works
too and is equivalent.

Blocking the first adapter means the next one is taken: the browser goes on to
the first adapter that is not on the list. It can only choose among the adapters
the system shows to its process. Windows may show fewer in a remote session, or
by the per-program graphics setting, than a tool such as Device Manager lists.

If every adapter is on the list, no hardware adapter is chosen. The browser then
falls back the way it does when GPU initialisation fails (software rendering,
unless that is disabled by other switches).

The list wins over a request for a specific adapter: `--use-adapter-luid` or an
ANGLE device-id request naming a blocked adapter does not select it.

## Covered

| Area | Windows | Linux |
|---|---|---|
| GPU info collection | DXGI adapter list, the Direct3D 11 feature probe, the Direct3D 12 version probe, NPUs (DXCore) | the PCI scan, and the Vulkan scan used when it finds nothing |
| ANGLE | Direct3D 11 adapter choice (default, by LUID, by device id) | Vulkan physical device choice; EGL device choice when ANGLE picks an EGL device itself |
| Chromium's own Vulkan | physical device list | physical device list |
| Dawn (WebGPU, Graphite) | Direct3D 11 and 12 adapter discovery, including the by-LUID path; Vulkan | Vulkan |
| Video | Media Foundation device manager, hardware encoder enumeration, the encoder's adapter lookup | VA-API device choice |
| WebNN | the ONNX Runtime GPU and NPU pick | - |
| WebXR | the Direct3D 11.1 adapter search and the texture helper | - |
| Ozone/Wayland | - | the DRM render-node probe |
| OpenGL on Mesa's d3d12 driver | - | Mesa's DXCore adapter choice (WSL, Hyper-V GPU-PV), see below |

DirectComposition, the shared-image factory and the Direct3D 11/12 video
decoders have no enumeration of their own: they take the device ANGLE created,
so they follow ANGLE's choice.

## Linux on Mesa's d3d12 driver

In WSL and in a Hyper-V guest with GPU-PV (`/dev/dxg`, `libdxcore.so`), OpenGL
runs on Mesa's d3d12 driver and Mesa chooses the adapter inside the driver, from
the DXCore adapter list: the one whose description contains
`MESA_D3D12_DEFAULT_ADAPTER_NAME`, else the first integrated adapter, else the
first. The browser has nothing to skip there, so the GPU process reads the same
DXCore list before Mesa is loaded and works out Mesa's choice:

- the choice is not on the list: nothing changes;
- the choice is on the list and another adapter is not: the GPU process sets
  `MESA_D3D12_DEFAULT_ADAPTER_NAME` to that adapter's description;
- every adapter is on the list: it sets `GALLIUM_DRIVER=llvmpipe` and
  `LIBGL_ALWAYS_SOFTWARE=1`, and OpenGL renders in software. Both are
  process-wide: a GPU of the guest's own (a DDA device with its own Mesa driver)
  renders in software too.

One warning names the skipped adapter. The ids are DXCore's, the host GPU's PCI
ids (`10de:249c`), not those of the `1414:008e` device `lspci` shows in the
guest. Without `libdxcore.so` this does nothing. A description longer than
Mesa's 256-byte buffer is never used as a name. With `--in-process-gpu` the GPU
runs in the browser process, the GPU process's start-up is not reached and Mesa
is not steered.

## Not covered

- **Output lookups on Windows.** Finding the monitor a window is on (vsync, HDR
  metadata, overlay information, Media Foundation's display queries) walks every
  adapter's outputs without creating a device. These are left alone on purpose:
  when the blocked adapter owns the only display output, skipping it there would
  break them.
- **Screen capture** (WebRTC desktop capture on Windows, the PipeWire/EGL path
  on Linux) needs a device on the adapter that owns the captured output and is
  not filtered.
- **Linux, when the windowing system picks the GPU.** With ANGLE's OpenGL
  backend on a native X11 or Wayland display, and for the GBM device the X
  server hands out through DRI3, the driver or the display server chooses the
  GPU; there is no enumeration in the browser to filter. Use the driver's own
  controls there (for Mesa, `DRI_PRIME` and `MESA_VK_DEVICE_SELECT`). The one
  exception is Mesa's d3d12 driver, above.
- **V4L2 video devices** have no PCI identity to match.
- **Explicit device paths** (`--render-node-override`,
  `--hardware-video-device-path`) are taken as given.
- **The legacy Media Foundation encoder enumeration** used when `MFTEnum2` is
  not available.
- Other operating systems, the remoting host and ChromeOS-only code.

The switch keeps the browser from using an adapter. It does not hide the
adapter from the operating system or from other processes.

## Status

The parse-and-match code has a standalone test (`src/`), and so has the Mesa
d3d12 choice, which also lists a machine's DXCore adapters
(`gpu_adapter_mesa_d3d12_test.cc`; it also runs the real DXCore enumeration and
`ApplyToEnvironment`, and passes under clang's CFI). Patch `0005` was compiled
into the Linux build (run 48680881375, before its CFI fix), not yet into a
Windows one; on Windows its code is behind `BUILDFLAG(IS_LINUX)`. The DXCore
calls are exempt from CFI (`cfi-icall`, `cfi-vcall`, `cfi-nvcall`): they go
through `dlsym()` and `libdxcore.so`'s vtables, which an official build's CFI
would otherwise stop at the first call. The four ANGLE files
that build on Linux pass a compiler syntax check against the Chromium tree.
Everything else is first compiled by the build workflows; behaviour on real
hardware has to be confirmed per machine with `chrome://gpu` and the log.

## Layout

- `src/gpu_adapter_blocklist.h`: the self-contained header. The patches add
  three identical copies (Chromium `gpu/config`, ANGLE `common`, Dawn `common`),
  because the three trees share no base library. Change `src/` first, then the
  copies.
- `patches/gpu-adapter-blocklist/0001`: core (Chromium `gpu/`, `content/`).
- `0002`: ANGLE. `0003`: Dawn. `0004`: media, WebNN, WebXR, Ozone/Wayland.
- `0005`: Mesa's d3d12 adapter choice on Linux; `src/gpu_adapter_mesa_d3d12.h`
  is its header, copied into Chromium `gpu/config` (change `src/` first).
  The parts after `0001` can be dropped from `patches/series` on their own.
