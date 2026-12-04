# ungoogled-chromium-bin

Builds of [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium)
for Windows (x64) and Linux (x64) with a small patch set on top.

The builds use upstream's own packaging
([ungoogled-chromium-windows](https://github.com/ungoogled-software/ungoogled-chromium-windows),
[ungoogled-chromium-portablelinux](https://github.com/ungoogled-software/ungoogled-chromium-portablelinux))
at a pinned commit; this repository adds only its patches and the workflows that
run the build.

Nothing here is affiliated with or endorsed by the ungoogled-chromium project.

## Patches

| Patch set | What it adds |
|---|---|
| [gpu-adapter-blocklist](docs/gpu-adapter-blocklist.md) | `--gpu-adapter-blocklist=<vendor>:<device>[,...]`: GPU adapters the browser must not create a device on |

`patches/series` lists them in the order they are applied, after upstream's own
series.

## Building

The workflows in `.github/workflows` run on GitHub's hosted runners:

- `build-linux`: the portable Linux build (AppImage and tar.xz artifacts);
- `build-windows`: the Windows x64 build (installer and zip artifacts);
- `package-linux`: packages the build tree of an earlier `build-linux` run again,
  without compiling (push the built commit as `package/linux/<run id>`).

Each checks out upstream's packaging at the commit pinned in the workflow's
`env`, checks this repository out beside it, and runs `scripts/inject.py`, which
appends `patches/series` to upstream's series. From there the build is
upstream's. One addition: the object files of the sources our patches touch are
compiled first (`scripts/early_objects.py`), so a compile error in them fails the
first job.

Start a build from the Actions tab, or push a branch named `build/linux/<name>`
or `build/windows/<name>` to build that commit.

To move to a new upstream version: change the two pinned commits in the workflow,
rebase the patches on that Chromium version, and build.

## License

BSD-3-Clause, see [LICENSE](LICENSE). Upstream components keep their own licenses.
