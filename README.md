# ungoogled-chromium-bin

**ungoogled-chromium-bin** - ungoogled-chromium for Windows (x64) and Linux (x64), built with a small patch set on top.

[![License](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](LICENSE)

The builds use the packaging of [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium)
([Windows](https://github.com/ungoogled-software/ungoogled-chromium-windows),
[portable Linux](https://github.com/ungoogled-software/ungoogled-chromium-portablelinux))
at a pinned commit; this repository adds only its patches and what runs the
build. Nothing here is affiliated with or endorsed by the ungoogled-chromium
project.

## Highlights

- **Choose the GPU** - `--gpu-adapter-blocklist` names the adapters the browser must not use.
- **Faster code** - an AVX2 build with `-O3` and profile-guided optimization.
- **More video** - HEVC, MPEG-2 and AC-3 decoding.
- **Small conveniences** - tab and bookmark flags, stricter DNS-over-HTTPS.

The processor must support x86-64-v3, AVX2 included: Intel Haswell, AMD
Excavator, or newer.

## Install

Download the package from
[Releases](https://github.com/bitthief/ungoogled-chromium-bin/releases) and check
it against `SHA256SUMS`:

- **Linux**: unpack the `.tar.xz` and start `chrome` in its folder;
- **Windows**: unpack the `.zip` and start `chrome.exe`.

There is no updater: a new version is a new download.

## Usage

```sh
chrome --gpu-adapter-blocklist=1002:1638     # never use this GPU; take the next one
```

`chrome://gpu` shows the ids of the adapters. All other switches are
[Chromium's](https://peter.sh/experiments/chromium-command-line-switches/) and
[ungoogled-chromium's](https://github.com/ungoogled-software/ungoogled-chromium/blob/master/docs/flags.md).

## Patches

| Patch set | What it adds |
|---|---|
| [gpu-adapter-blocklist](docs/gpu-adapter-blocklist.md) | `--gpu-adapter-blocklist=<vendor>:<device>[,...]`: GPU adapters the browser must not create a device on |
| [optimization, pgo, codecs, usability, privacy](docs/thorium-picks.md) | taken from or modelled on Thorium: an AVX2 build with `-O3` (on Linux tuned for AMD Zen 3), profile-guided optimization on Linux, HEVC/MPEG-2/AC-3 decoding, tab and bookmark flags, DNS-over-HTTPS hardening |

`patches/series` lists the patches in the order they are applied, after
upstream's own series. The first path component is the patch's group, and
`groups.txt` names the groups a build takes.

## Building

The workflows in `.github/workflows` run on GitHub's hosted runners:

- `build-linux`: the portable Linux build (AppImage and tar.xz artifacts);
- `build-windows`: the Windows x64 build (installer and zip artifacts);
- `package-linux`: packages the build tree of an earlier `build-linux` run again,
  without compiling (push the built commit as `package/linux/<run id>`).

Both packages can also be built on a rented server, without the workflows:
[Linux](docs/linux-server-build.md), [Windows, cross-built](docs/windows-cross-build.md).

Each checks out upstream's packaging at the commit pinned in the workflow's
`env`, checks this repository out beside it, and runs `scripts/inject.py`, which
appends the chosen groups' entries of `patches/series` to upstream's series and
their build arguments (`args/`) to upstream's flags file. From there the build is
upstream's. One addition: the object files of the sources our patches touch are
compiled first (`scripts/early_objects.py`), so a compile error in them fails the
first job.

Start a build from the Actions tab (optionally naming the groups), or push a
branch named `build/linux/<name>` or `build/windows/<name>` to build that commit
with the groups in its `groups.txt`.

A release (tag `<chromium version>-ngNN`) carries the Linux tar.xz and the
Windows zip, each with its line in `SHA256SUMS`. A build for one platform only is
published as a prerelease, so that tools which pick the latest stable release (a
package updater, for instance) never take a release without their platform's
file.

To move to a new upstream version: change the two pinned commits in the workflow,
rebase the patches on that Chromium version, and build.

## License

BSD-3-Clause, see [LICENSE](LICENSE). Upstream components keep their own licenses;
those of the projects patches were taken from are in `licenses/`.
