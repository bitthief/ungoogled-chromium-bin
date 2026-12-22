# Linux x86-64 built on a rented server

`scripts/linux-server/build.sh` builds the portable Linux package (tar.xz and AppImage) in one go on a Linux server
(Ubuntu 26.04, root; 16 or more CPUs with AVX2, 32 GB of RAM, 150 GB of disk), instead of the ten-part chain that the
hosted runners' job limit asks for in `build-linux`. Upstream's packaging at a pinned commit does the work, in
upstream's own container images: its prepare step, its ninja targets, its packaging script.

    OURS_COMMIT=<full sha of the patch set> bash build.sh

- `OURS_COMMIT` is required. `OURS_URL` names another place to clone it from, such as a git bundle on the server.
- The results are in `/w/out`: the two packages, `SHA256SUMS`, `args.gn`, `versions.txt`, `sccache.stats`.
- A rerun with the same commits keeps the prepared tree and what ninja has built; other commits start from an empty tree.
- 24 GB of swap are added: the ThinLTO link is the peak of memory use.

## The compiler cache
Optional: `/dev/shm/sccache.env` with `SCCACHE_WEBDAV_*` lines (RAM only, owner 1000:1000, mode 600). `compile.sh`, the
half that runs in the container, reads it with the trace off, in the same block as the Windows recipe
([windows-cross-build.md](windows-cross-build.md), "Secrets and the trace"), and hands it to the sccache server alone.
`base` is compiled first: unless the statistics show writes to the WebDAV cache without errors, the build goes on without
the cache. With it on, `use_clang_modules=false` is set (a modules compile cannot be cached): the same code, compiled
without modules. Without it `args.gn` is upstream's with this repository's arguments.

## What is pinned
The two packaging commits, the source tarball and sccache by sha256, appimagetool by upstream's own check. Not pinned,
because upstream's scripts fetch them by themselves: Rust (rustup's stable), the packages in the container images, and,
by revision, clang, Google's Rust and crubit. `versions.txt` records the compilers' versions.

## Tests
`bash scripts/linux-server/test-compile.sh` before a build and after a change: the secret block and the cache check are
the Windows recipe's word for word and pass its tests, and `compile.sh` runs on stubs without a cache, with one that
works and with one that fails.
