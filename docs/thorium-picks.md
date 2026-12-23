# Patches taken from Thorium

[Thorium](https://github.com/Alex313031/thorium) is a Chromium fork built for
speed and with many interface options. It is not de-googled. This repository
stays on ungoogled-chromium and takes from Thorium the parts that fit: compiler
optimization, codecs, and interface flags.

Source: Thorium commit `e37a4747` (its last one written against Chromium 158,
`158.0.8127.106`), distributed under BSD-3-Clause, see
`licenses/Thorium-LICENSE.md`. Thorium's own inventory says that not every patch's
origin has been reviewed; where a patch names an earlier author, its text is kept. The HEVC
patches follow
[StaZhu/enable-chromium-hevc-hardware-decoding](https://github.com/StaZhu/enable-chromium-hevc-hardware-decoding)
(MIT, `licenses/enable-chromium-hevc-hardware-decoding-LICENSE`). Each patch
file names its origin in its header.

## Groups

A build takes the groups listed in `groups.txt` (or named when the workflow is
started by hand). A group is a folder under `patches/` and, where it needs build
arguments, a file under `args/`.

### `optimization`

`patches/optimization/cpu-target-and-o3.patch` adds three build arguments;
`args/optimization.gn` sets them:

| Argument | Set to | Meaning |
|---|---|---|
| `ucb_x86_march` | `x86-64-v3` | instruction set of all x64 code: AVX, AVX2, FMA, BMI1/2, F16C, LZCNT, MOVBE |
| `ucb_x86_mtune` | `znver3`, Linux only | the CPU the code is scheduled for (AMD Zen 3) |
| `ucb_optimize_o3` | `true` | `-O3` instead of `-O2` where Chromium optimizes for speed |

On Windows the instruction set is given as `/arch:AVX2` (clang-cl's Haswell
target, which contains x86-64-v3): a `/clang:-march` would override the `/arch`
of the few files Chromium compiles for AVX-512.

The tuning is set in `args/optimization.linux.gn` and not on Windows: with
`-mtune=znver3` Chromium 158's compiler produces a `base` object the Windows
linker rejects (`Missing .seh_endepilogue in logging::GetVlogLevelHelper`).

The binary needs a CPU with x86-64-v3 (Intel Haswell or later, AMD Excavator or
later). It runs on any such CPU; only the tuning is specific to Zen 3.

Why not `-march=znver3`: the build runs programs it has just compiled (the V8
snapshot generator, protoc and others) on the machine that builds. The hosted
CI runners are a mix of AMD and Intel CPUs, and an Intel one stops at the first
Zen-only instruction. What `znver3` adds beyond x86-64-v3 (SHA, VAES, CLZERO and
similar) is hardly ever chosen by the compiler by itself, so the difference in
generated code is small. On a Zen 3 build machine, set `ucb_x86_march="znver3"`.

This patch is written for this repository; the idea and the `-O3` placement
follow Thorium's `thorium-build-config-and-simd.patch`. Thorium's link-time
optimizer tuning (`--lto-O2`, the `-mllvm` options) is not taken.

### `pgo` (Linux)

`args/pgo.linux.gn` sets `chrome_pgo_phase=2`: profile-guided optimization with
the profile Chromium publishes, which is part of the source tarball. The Windows
packaging already builds this way; upstream's Linux packaging does not. No patch.

### `codecs`

| Patch | Adds |
|---|---|
| `ffmpeg-hevc-ac3-eac3-decoders.patch` | ffmpeg built with the HEVC decoder and parser and the AC-3 and E-AC-3 decoders, parsers and demuxers |
| `media-hevc-mpeg2-ac3-eac3.patch` | Chromium uses them: HEVC and MPEG-2 video, AC-3 and E-AC-3 audio in software; WebRTC H.265 L1T2/L1T3 |

HLS playback needs nothing: `enable_hls_demuxer` follows `proprietary_codecs`,
which upstream's packaging already sets.

`args/codecs.gn` sets `enable_platform_ac3_eac3_audio=true`. These formats are
patent-encumbered in some countries; whether you may use them is for you to
check.

### `usability`

Flags, all off by default, in `chrome://flags` (search for "ungoogled-chromium-bin"):

| Patch | Flag | What it does |
|---|---|---|
| `auto-dark-mode` | `--auto-dark-mode` | Linux: follow the GTK theme's light or dark colours |
| `encrypted-client-hello` | `--encrypted-client-hello=enabled\|disabled` | override TLS Encrypted ClientHello |
| `custom-tab-width` | `--custom-tab-width=60…400` | standard tab width |
| `double-click-close-tab` | `--double-click-close-tab` | double click closes a tab |
| `right-click-close-tab` | feature `RightClickToCloseTab` | right click closes a tab, Shift+right click opens the menu |
| `hover-activate-tab` | feature `HoverActivateTab` | hovering activates a tab after a delay |
| `open-bookmarks-in-new-tab` | feature `OpenBookmarksInNewTab` | a bookmark click opens a new tab |
| `open-omnibox-url-in-new-tab` | feature `OpenOmniboxUrlInNewTab` | address-bar navigations open a new tab |
| `multi-column-bookmarks` | feature `MultiColumnBookmarks` | long bookmark folder menus in columns |

Changed defaults:

| Patch | Default |
|---|---|
| `increase-dnr-limits` | higher declarativeNetRequest rule limits for content-blocking extensions |
| `parallel-downloading` | parallel downloading on |
| `quiet-notification-defaults` | quiet notification permission prompts |
| `disable-ai-entrypoints` | the Glic toolbar pin, the AI-mode button in the address bar and one Lens feature off |
| `disable-feature-promos` | no in-product promotion bubbles |

`flag-entries.patch` registers the flags and comes after the patches it names;
`multi-column-bookmarks.patch` follows it and adds its own entry.

### `privacy`

Both come from [Cromite](https://github.com/uazo/cromite) through Thorium and
are GPL-3.0 (`licenses/Cromite-LICENSE`); a binary built with this group is a
combined work under that licence.

| Patch | What it does |
|---|---|
| `keep-doh-on-managed-devices` | DNS over HTTPS is not switched off because the device has policies or parental controls; a policy can still turn it off |
| `reduce-doh-request-headers` | DoH requests carry no Accept-Language, User-Agent or Referer and advertise no brotli or zstd |

## Already in ungoogled-chromium

Thorium carries these too, taken from ungoogled-chromium, so there is nothing to
add: Manifest V2 extensions, close confirmation, custom new tab page, tab hover
cards, clear data on exit, close window with last tab, hide extensions menu,
hide tab close buttons, scroll tabs, keep expired flags, keep all history,
disabled download quarantine, disabled field-trial fetching, disabled privacy
sandbox.

## Left out

- **Anything Google**: Thorium's default API keys, sync and sign-in support.
- **Branding and its user interface**: icons, names, the "Thorium 2024" tab and
  toolbar look and what depends on it (rectangular tabs, the restored download
  shelf, the restore-tab button, the classic omnibox).
- **Weaker security defaults**: allowing insecure downloads, hiding the warning
  for unsafe command-line flags.
- **Android-only patches** (extension support, extensions in Incognito): they
  belong to an Android build, which this repository does not have yet.
- **A bundled Widevine module**: Thorium ships Google's decryption module inside
  its packages. Widevine stays enabled here as upstream has it, and the module is
  installed on the machine, not published with the build.
- **Preinstalled uBlock Origin**: an extension is better installed by policy.
- Widevine changes (ungoogled-chromium's handling is kept), FTP support, the
  Windows GDI font rendering, the installer changes, ChromeOS and Raspberry Pi
  parts.

Candidates for a later round, each needing work to fit without the Thorium
interface patches: the download shelf, Global Privacy
Control, the reader-mode button, the context-menu search engines.

## Status

Every patch applies exactly, in series order, to Chromium 159.0.8154.112 with
upstream's Linux series and with upstream's Windows series. All the groups in
`groups.txt` are compiled into the Linux and the Windows build of that version;
`pgo` sets its argument on Linux only (upstream's Windows arguments have it).
A group that is new or re-picked is tested by its first build; add one at a time.
