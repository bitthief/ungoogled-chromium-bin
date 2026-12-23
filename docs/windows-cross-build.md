# Windows x64 cross-built on Linux

`scripts/wincross/build.sh` builds the Windows x64 zip of ungoogled-chromium with this repository's patch set on a
Linux server (Ubuntu 26.04, root), instead of a Windows build machine. It is one recipe: every step leaves a stamp in
`/w/st`, so a rerun after a failure resumes where it stopped. A step that runs again clears the stamps of every later
step, and a change of version, commits, tool versions, pins or `SYMBOLS` (0, 1 or 2) clears them all, as does a `/w`
with stamps and no KEY file, so a reused `/w` never keeps a step built from other inputs; a final `args.gn` that differs
from the last build's (sccache on or off) builds and packages again. A change to the recipe itself is not in KEY:
clear the stamps of the steps it alters by hand (`rm /w/st/<step>.done`). Our patch set is `OURS_COMMIT`, required:
`OURS_COMMIT=<full sha> bash build.sh`. The recipe's pins are 159.0.8154.112's: `OURS_COMMIT` is a commit whose patch set
is for that version (after 8282e90; older ones are for 158); `OURS_URL` names another place to clone it from, such as a git bundle on the server.
Put no token in it: the script runs with the trace on, so the address is printed into the log.

A rented server is billed until it is deleted, also when the build failed or the server is switched off: copy `/w/out`,
then delete the server.

## Inputs, placed before the run
- `/w/in/msvc-toolchain-158.tar.zst` - the MSVC toolchain and Windows SDK as Chromium's `vs_toolchain` packs them
  (made once on a Windows machine); its sha256 is `MSVC_SHA256` in the script.
- `/w/in/<PGO_FILE>` - the PGO profile the source's `chrome/build/win64.pgo.txt` names; `PGO_FILE` and `PGO_SHA256` in
  the script (without them the build refuses to start). It is a public download:
  `https://storage.googleapis.com/chromium-optimization-profiles/pgo_profiles/<PGO_FILE>`. The MSVC tarball is
  not published: Microsoft's licence does not allow it.
- `/w/in/stock-files.txt` - the file list of the stock ungoogled-chromium zip of the same version, one line per file:
  its path below the zip's top folder (`chrome.exe`, `locales/en-US.pak`), a TAB, its size in bytes; sha256 pinned in
  the script (`STOCK_FILES_SHA256`). The package step refuses a zip that lacks a stock file.
- `/w/in/d3dcompiler_47.dll` - a fallback only (Microsoft's redistributable, sha256 pinned in the script); the SDK's
  `Redist/D3D/x64` copy comes first.
- Optional: `/dev/shm/sccache.env` with `SCCACHE_WEBDAV_*` lines (RAM only; read with the trace off, so the password
  never reaches the build log) - sccache over WebDAV. With it on,
  `use_clang_modules=false` is set (a modules compile is not cacheable), and a smoke compile must reach the
  cache without errors before the full build uses it.
- `SYMBOLS=1` (the default) keeps `symbol_level=1` and ships the PDBs zstd-compressed beside the zip; the zip itself is
  the same as a release build's.

Every input and download is pinned in the script itself, never checked against a sums file beside it (devtools'
`node_modules/esbuild` too: the JS package and its linux-x64 binary from npm's registry by sha256, never npm's install
script). The exceptions are what Chromium's own scripts fetch by revision over TLS - clang (`update.py`), Rust
(`update_rust.py`) and the sysroot (`install-sysroot.py`, against its own sha256 list) - and `rc`, checked against the
source's `rc.sha1`.

## Secrets and the trace
`build.sh` runs under `set -x`, so whatever it reads with the trace on is in the build log. The one place a secret is
read is the block between `# secret-read: begin` and `# secret-read: end`, with the trace off. The env file is parsed
there, never sourced (nothing in it runs, no error echoes a line), only its `SCCACHE_WEBDAV_*` names are taken, and they
go to the sccache server's start alone: exported only in the subshell that execs it, so ninja, the compilers and every
later child never hold
them; the values reach sccache through a subshell's environment that execs it, never a command line. CRLF line
ends and an `export ` prefix are taken; without ENDPOINT, USERNAME and PASSWORD the build says which name is missing and
goes on without sccache, and the smoke check also wants the stats to name the WebDAV cache. Run
`bash scripts/wincross/test-steps.sh` (the stamps, the output folder and a dropped cache), `bash scripts/wincross/test-secret-trace.sh` and `bash scripts/wincross/test-smoke-stats.sh` (the cache check on a real
WebDAV run's stats) before every build and after every change to the recipe: the secret test runs that
block with a seeded value and fails if the value reaches the trace, if the server does not get it, if it stays in the
build's environment, if a line of the file runs, if `/dev/shm` is read anywhere else, if a
`*PASSWORD*`/`*TOKEN*`/`*SECRET*` variable is expanded outside the block, or if the build prints its environment.
A new secret goes inside that block, never anywhere else.

Run `bash scripts/linux-server/test-compile.sh` too: it alone checks that the secret block and the cache check are word for
word the Linux server recipe's, and it reads the line here that drops the cache (`test-steps.sh` runs that line on stubs). No
CI job runs any of these tests: they run only when somebody runs them.

## Output
`/w/out`: the zip, `SHA256SUMS`, `args.gn`, `versions.txt` (the commits and the compilers), `sccache.stats` (only
from a build that used the cache), the PDBs, `filescfg-snapshot.txt`. The folder is emptied when a step runs, so a run that
fails in a step leaves no earlier zip in it; a rerun with nothing to do keeps it.

A run that is refused or stops before its first step keeps it too: the earlier zip is still there, and its `SHA256SUMS` is
still valid. Examples: no full `OURS_COMMIT`, a bad `SYMBOLS`, or a rerun with the same inputs whose mount of `/w/vs` or
`gn gen` fails. So take the zip only after a run that ended with `WINCROSS-DONE`, and check that `versions.txt` names the
commit you asked for (`patches`).

## What differs from a native build
- `snapshot_blob.bin` instead of `v8_context_snapshot.bin`: the cross-build makes no context snapshot. `FILES.cfg` leaves
  `snapshot_blob.bin` out, so the package step adds it (without it chrome.exe dies at start with
  `gin\v8_initializer.cc: Error loading V8 startup snapshot file`), and refuses a zip with neither.
- `d3dcompiler_47.dll` is added the same way (the target `chrome` alone does not copy it).
- The 48 prebuilt `.tlb` files under `third_party/win_build_output` that `pruning.list` deletes are put back from the
  same pinned tarball (midl.py needs them on a Linux host); the step fails unless every one is restored.
- With sccache on, `use_clang_modules=false` (a Clang-modules compile is not cacheable): the same code, compiled without
  modules.
- `symbol_level=1` by default (`SYMBOLS=1`), not the release flags' 0: the PDBs ship beside the zip, and `chrome.dll`
  and the other binaries carry their debug directory.
- `resources.pak` is about 3.6 MB smaller: the WebUI code cache (`*_code_cache_resources.pak`) is generated only when
  the host toolchain is the target's (`ui/webui/webui_features.gni`, crbug.com/399764218). WebUI pages compile their
  JavaScript when they open instead; nothing is missing functionally.

## Checked
158.0.8127.107-1.1 (2026-12-17): started on Windows 11 with a new profile, GPU on, settings, side panels, video and a
headless `--dump-dom` run - no crash.
