#!/bin/bash
# linux-server: ungoogled-chromium for Linux x86-64 built in one go on a rented Linux server (docs/linux-server-build.md).
# Upstream's own packaging at a pinned commit does the work, in upstream's own container images; this script replaces only
# what the hosted CI needs for its job limit (the ten-part chain) and adds the compiler cache.
#   OURS_COMMIT=<sha> bash build.sh        as root on Ubuntu 26.04 with 16 or more CPUs, 32 GB RAM and 150 GB of disk
# Optional: /dev/shm/sccache.env (SCCACHE_WEBDAV_* lines, RAM only, owner 1000:1000 mode 600), read by compile.sh alone.
# Results in /w/out. A rerun with the same inputs keeps a prepared tree and ninja's work.
set -euxo pipefail
V=159.0.8154.112; W=/w; R=$W/repo; OUT=$W/out
# first of all: never an earlier run's packages beside a run that failed or was refused
rm -rf -- "$OUT"; mkdir -p "$OUT" $W/st $W/dl
UPSTREAM_COMMIT=ce17c04d895ea10bec896f9bad096842bae99fce; UNGOOGLED_COMMIT=f14b2da7fafc8546ae2b303fcbb5df360ecb04a3
# our patches' commit: a required parameter, no default, so no build takes an old set
OURS_COMMIT=${OURS_COMMIT:-}
[[ $OURS_COMMIT =~ ^[0-9a-f]{40}$ ]] || { echo "OURS_COMMIT (the full commit sha of our patches) is required" >&2; exit 2; }
# where that commit is fetched from: this repository, or a bundle file put on the server beforehand
OURS_URL=${OURS_URL:-https://github.com/bitthief/ungoogled-chromium-bin}
SCCACHE=0.21.0
# pinned here, never from a sums file beside the download. What upstream's scripts fetch by themselves is not: Rust
# (rustup's stable), clang and Google's Rust by revision, crubit by revision, the images' packages; versions.txt records them
CHROMIUM_SHA256=3a8baafad4d3c8d02d4be08255a64494e5f00487aaeb678a1a15f33b91d8b9ba  # chromium-$V-lite.tar.xz
SCCACHE_SHA256=178e37c0b0d48f8f95f72b6ea9e1f2c1327be93822dc98de36d25c851dc65c80   # sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz
grep -qw avx2 /proc/cpuinfo || { echo "this CPU lacks AVX2: the build runs programs made for x86-64-v3" >&2; exit 2; }
# checked before the hours of work: compile.sh reads it as the container's user, and nobody else may
if [ -f /dev/shm/sccache.env ]; then f=$(stat -c '%u:%g %a' /dev/shm/sccache.env); [ "$f" = "1000:1000 600" ] || { echo "/dev/shm/sccache.env is $f, not 1000:1000 600" >&2; exit 2; }; fi
KEY="$V $UPSTREAM_COMMIT $UNGOOGLED_COMMIT $OURS_COMMIT $CHROMIUM_SHA256 $SCCACHE_SHA256"
if [ "$(cat $W/st/KEY 2>/dev/null || true)" != "$KEY" ]; then rm -f $W/st/*.done; echo "$KEY" > $W/st/KEY; fi

export DEBIAN_FRONTEND=noninteractive
if [ ! -f $W/st/pkgs.done ]; then
  echo "=== pkgs $(date -u +%T)"
  # one command a line: set -e does not stop at one that fails before an &&, and the step would be stamped
  apt-get update -q
  apt-get install -yq git python3 curl ca-certificates xz-utils docker.io docker-buildx >/dev/null
  systemctl start docker
  # the ThinLTO link is the memory's peak: swap keeps a 32 GB server from the OOM killer
  [ -f $W/swap ] || { fallocate -l 24G $W/swap; chmod 600 $W/swap; mkswap -q $W/swap; }
  touch $W/st/pkgs.done; fi
[[ $'\n'$(swapon --show=NAME --noheadings)$'\n' == *$'\n'$W/swap$'\n'* ]] || swapon $W/swap

if [ ! -f $W/st/source.done ]; then
  echo "=== source $(date -u +%T)"
  cd $W/dl && curl -fsSLO https://commondatastorage.googleapis.com/chromium-browser-official/chromium-$V-lite.tar.xz
  echo "$CHROMIUM_SHA256  chromium-$V-lite.tar.xz" | sha256sum -c
  curl -fsSLO https://github.com/mozilla/sccache/releases/download/v$SCCACHE/sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz
  echo "$SCCACHE_SHA256  sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz" | sha256sum -c
  tar -xzf sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz --strip-components=1 sccache-v$SCCACHE-x86_64-unknown-linux-musl/sccache
  chmod 755 sccache
  touch $W/st/source.done; fi

if [ ! -f $W/st/prepare.done ]; then
  echo "=== prepare $(date -u +%T)"
  # upstream's prepare step is made for an empty tree (it clones and links without looking): always from the start
  rm -rf -- "$R"
  git clone -q https://github.com/ungoogled-software/ungoogled-chromium-portablelinux $R
  git -C $R checkout -q $UPSTREAM_COMMIT; git -C $R submodule update --init -q
  test "$(git -C $R/ungoogled-chromium rev-parse HEAD)" = $UNGOOGLED_COMMIT
  test "$(cat $R/ungoogled-chromium/chromium_version.txt)" = $V
  git clone -q "$OURS_URL" $R/_ours; git -C $R/_ours checkout -q "$OURS_COMMIT"
  [ -f $R/_ours/scripts/linux-server/compile.sh ] || { echo "OURS_COMMIT $OURS_COMMIT has no scripts/linux-server/compile.sh: older than this recipe" >&2; exit 2; }
  (cd $R && python3 _ours/scripts/inject.py linux . "" && python3 _ours/scripts/package_fetch.py .)
  docker build -q -t chromium-builder:trixie-slim -f $R/docker/build.Dockerfile $R/docker
  # upstream's downloader takes a file that is already there; it checks it once more against Google's list
  mkdir -p $R/build/download_cache; cp --reflink=auto $W/dl/chromium-$V-lite.tar.xz $R/build/download_cache/
  chown -R 1000:1000 $R
  docker run --rm --init -u 1000:1000 -e HOME=/home/builder -e ARCH=x86_64 -e _prepare_only=true -e _gha_final=false \
    -v $R:/repo chromium-builder:trixie-slim bash /repo/.github/scripts/build.sh
  touch $W/st/prepare.done; fi

echo "=== compile $(date -u +%T)"
rm -f -- "$R/build/sccache.stats"   # an earlier run's: this one may go without the cache
cc=(); [ ! -f /dev/shm/sccache.env ] || cc=(-v /dev/shm/sccache.env:/dev/shm/sccache.env:ro -v "$W/dl/sccache:/usr/local/bin/sccache:ro")
docker run --rm --init -u 1000:1000 -e HOME=/home/builder -e ARCH=x86_64 --ulimit nofile=65536:65536 "${cc[@]}" \
  -v $R:/repo chromium-builder:trixie-slim bash /repo/_ours/scripts/linux-server/compile.sh

echo "=== package $(date -u +%T)"
rm -rf -- "$R/build/release"
(cd $R/docker && bash $R/package/docker-package.sh)
cp $R/build/release/*.tar.xz $R/build/release/*.AppImage $OUT/
cp $R/build/src/out/Default/args.gn $OUT/
{ echo "chromium $V"; echo "packaging $UPSTREAM_COMMIT"; echo "ungoogled-chromium $UNGOOGLED_COMMIT"; echo "patches $OURS_COMMIT"
  cat $R/build/versions.txt; } > $OUT/versions.txt
[ ! -f $R/build/sccache.stats ] || cp $R/build/sccache.stats $OUT/
n=$(find $OUT -name "ungoogled-chromium-$V-1-x86_64*" -size +50M | wc -l)
[ "$n" = 2 ] || { echo "package: $n of 2 files in $OUT" >&2; exit 2; }
(cd $OUT && sha256sum -- *.tar.xz *.AppImage args.gn versions.txt > SHA256SUMS)
ls -l $OUT
echo LINUX-SERVER-DONE
