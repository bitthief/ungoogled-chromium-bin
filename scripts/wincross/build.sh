#!/bin/bash
# wincross: ungoogled-chromium for Windows x64 cross-built on a Linux (Ubuntu 26.04) server.
# One recipe with the first cross-build's hand fixes folded in (docs/windows-cross-build.md).
# Inputs placed beforehand: /w/in/msvc-toolchain-158.tar.zst and /w/in/<PGO_FILE> (sha256 pinned below), /w/in/stock-files.txt
# (stock ungoogled-chromium's zip listing, path TAB size), /w/in/d3dcompiler_47.dll (a fallback only: Microsoft's
# redistributable from stock's zip, Authenticode-verified, sha256 pinned below; the SDK's Redist/D3D comes first), optional
# /dev/shm/sccache.env (SCCACHE_WEBDAV_* lines; RAM only). Each step leaves a stamp in /w/st so a rerun resumes.
set -euxo pipefail
V=159.0.8154.112; W=/w; S=$W/src; UW=$W/uw; U=$UW/ungoogled-chromium; IN=$W/in; OUT=$W/out
UW_COMMIT=605b889833622c8886334b148c7719ddaef1b856; U_COMMIT=f14b2da7fafc8546ae2b303fcbb5df360ecb04a3
# our patches' commit: a required parameter (OURS_COMMIT=<sha> bash build.sh), no default, so no build takes an old set
OURS_COMMIT=${OURS_COMMIT:-}
[[ $OURS_COMMIT =~ ^[0-9a-f]{40}$ ]] || { echo "OURS_COMMIT (the full commit sha of our patches) is required" >&2; exit 2; }
OURS_URL=${OURS_URL:-https://github.com/bitthief/ungoogled-chromium-bin}   # or another place that holds the commit, a git bundle on the server
NODE=24.12.0; TS=7.0.2; ESBUILD=0.28.2; DBGENG=20260319.1511.0; SCCACHE=0.21.0
SYMBOLS=${SYMBOLS:-1}
[[ $SYMBOLS =~ ^[012]$ ]] || { echo "SYMBOLS must be 0, 1 or 2" >&2; exit 2; }
D3DC_SHA256=3e56c1a0867aa04cbca948b3664fcac5d51275865cd044a45a3fd6ce636ee914
# every download and input pinned here, never from a sums file beside the input (that would check a file against itself).
# The exceptions, fetched by Chromium's own scripts by revision over TLS: clang (update.py), Rust (update_rust.py) and the
# sysroot (install-sysroot.py, which checks its own sha256 list); rc is checked against the source's rc.sha1.
CHROMIUM_SHA256=3a8baafad4d3c8d02d4be08255a64494e5f00487aaeb678a1a15f33b91d8b9ba  # chromium-$V-lite.tar.xz
NODE_SHA256=bdebee276e58d0ef5448f3d5ac12c67daa963dd5e0a9bb621a53d1cefbc852fd      # node-v$NODE-linux-x64.tar.xz
SCCACHE_SHA256=178e37c0b0d48f8f95f72b6ea9e1f2c1327be93822dc98de36d25c851dc65c80   # sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz
STOCK_FILES_SHA256=e6548f0634d169ca7c64002c572ba68e76d865023339386a840200f2d5f26a47  # /w/in/stock-files.txt of stock $V-1.1
TS_SHA256=7ecad6f67377e831856367ab062ef394f21506a611405bf8ac0ff039348637d3        # typescript-linux-x64.tgz v$TS
ESBUILD_SHA256=9573bb2233aab0f9ea7647d5cca9726113cc1768de61d66b17267f4db84488f6   # @esbuild/linux-x64 $ESBUILD (the tarball whose sha512 is npm's integrity)
ESBUILD_JS_SHA256=e045f94c235c7adc50e77ba2a579c7bec41b496b6b47c3a7845f7c1e19959a88  # esbuild $ESBUILD, the JS package (sha512 = npm's integrity)
DBGENG_SHA256=875678516f9ceed4a1c8b9b106d165106fcaa38723ad7c584c47b95b231600de    # microsoft.debugging.platform.dbgeng $DBGENG
# the msvc tarball (built once from Microsoft's downloads; its name keeps 158, 159 wants the same SDK), its sum read
# from the whole file where it is kept on 2026-12-23 and equal to the sums file of the first cross-build; the win64 PGO profile the source names,
# from Google's bucket (chromium-optimization-profiles/pgo_profiles/), its sum from the download of the same day
MSVC_SHA256=769dd51a36c0befdd74f0a2037e9f53d1fa7a8faf56d6e3d07e8631220d9af58
PGO_FILE=chrome-win64-8154-1797443776-743fda63e7ec71aecb3075c0639c3ee30620b44c-9198c7ac1c942f15c86cdf7a60f9068ced03e7db.profdata
PGO_SHA256=c069cb96091ce54818e46e64d477f9ccc7a73807e9afceae4080c7b71370dccb
[[ $MSVC_SHA256 =~ ^[0-9a-f]{64}$ && $PGO_SHA256 =~ ^[0-9a-f]{64}$ && $PGO_FILE =~ ^[A-Za-z0-9._-]+\.profdata$ ]] \
  || { echo "MSVC_SHA256, PGO_FILE and PGO_SHA256 are not pinned in this script yet (docs/windows-cross-build.md)" >&2; exit 2; }
mkdir -p $W/st $W/dl $OUT
# stamps: <step>.done holds the step's place in ORDER; a step that runs again clears every later stamp, and stamps made
# for another version, commit set or pin set are all cleared (a reused /w never keeps a step built from other inputs)
ORDER="pkgs source msvc uw prune tlb windeps patches toolchains domsub hosttools vsfiles pgo sccache gn smoke ninja package"
# every input that changes what a step makes: the version, the commits, each pin and SYMBOLS
KEY="$V $UW_COMMIT $U_COMMIT $OURS_COMMIT $SYMBOLS $NODE $TS $ESBUILD $DBGENG $SCCACHE $CHROMIUM_SHA256 $NODE_SHA256 $SCCACHE_SHA256 $STOCK_FILES_SHA256 $TS_SHA256 $ESBUILD_SHA256 $ESBUILD_JS_SHA256 $DBGENG_SHA256 $D3DC_SHA256 $MSVC_SHA256 $PGO_FILE $PGO_SHA256"
# a /w with stamps but no KEY (made before KEY existed) is a change too
if [ "$(cat $W/st/KEY 2>/dev/null || true)" != "$KEY" ]; then echo "the inputs changed since the stamps were made (or no KEY): every step again"; find $W/st -maxdepth 1 -type f -delete; fi
echo "$KEY" > $W/st/KEY
idx() { local i=0 n; for n in $ORDER; do i=$((i+1)); [ "$n" = "$1" ] && { echo $i; return; }; done; echo "unknown step $1" >&2; exit 2; }
step() {
  [ -f $W/st/$1.done ] && return 1
  local me f; me=$(idx "$1") || exit 2; echo "=== $1 $(date -u +%T)"
  # a step that runs makes the finished package an old one: never an earlier run's zip beside a run that failed
  rm -rf -- "$OUT"; mkdir -p "$OUT"
  for f in $W/st/*.done; do
    [ -f "$f" ] || continue
    n=$(cat "$f"); if ! [[ $n =~ ^[0-9]+$ ]] || [ "$n" -gt "$me" ]; then echo "  clears ${f##*/}"; rm -f "$f"; fi
  done
  return 0
}
done_() { idx "$1" > $W/st/$1.done; }
# sccache's --show-stats after the smoke build: it wrote to the WebDAV cache (opendal prints the scheme in lower case:
# 'Cache location  webdav, name: ...'), wrote without errors or read every call from it (a rerun finds everything there), and
# nearly every call was cacheable.
# test-smoke-stats.sh runs it on a real WebDAV run's stats (testdata/)
smoke_ok() {
  grep -qiE '^Cache location[[:space:]]+webdav,' "$1" &&
  awk '/^Compilations /{c=$2} /^Cache write errors/{e=$4; se=1} /^Non-cacheable calls/{n=$3; sn=1} /^Average cache write/{a=$4} /^Cache hits +[0-9]/{h=$3} END{exit !(c+h>0 && se && e==0 && (c==0 || a>0) && sn && n<(c+h)/10)}' "$1"
}
export DEBIAN_FRONTEND=noninteractive
if step pkgs; then
  # one command a line: set -e does not stop at one that fails before an &&, and the step would be stamped
  apt-get update -q
  apt-get install -yq git python3 python3-venv msitools e2fsprogs xz-utils zstd ninja-build gperf bison flex \
    pkg-config curl ca-certificates p7zip-full unzip build-essential rsync npm golang clang-format clang lld python3-pip >/dev/null
  done_ pkgs; fi
if step source; then
  cd $W && curl -fsSLo chromium-$V-lite.tar.xz https://commondatastorage.googleapis.com/chromium-browser-official/chromium-$V-lite.tar.xz
  echo "$CHROMIUM_SHA256  chromium-$V-lite.tar.xz" | sha256sum -c
  rm -rf $S && mkdir -p $S && tar -C $S --strip-components=1 -xJf chromium-$V-lite.tar.xz
  done_ source; fi
if step msvc; then
  cd $IN && printf '%s  %s\n' "$MSVC_SHA256" msvc-toolchain-158.tar.zst "$PGO_SHA256" "$PGO_FILE" | sha256sum -c
  # a rerun unpacks into an empty folder: tar over an old $W/msvc would keep files the pinned tarball lacks
  rm -rf -- "$W/msvc"
  tar -I zstd -xf $IN/msvc-toolchain-158.tar.zst -C $W
  test -d $W/msvc/VC
  done_ msvc; fi
if step uw; then
  rm -rf $UW; git clone -q https://github.com/ungoogled-software/ungoogled-chromium-windows $UW
  git -C $UW checkout -q $UW_COMMIT; git -C $UW submodule update --init -q
  test "$(git -C $U rev-parse HEAD)" = $U_COMMIT
  git clone -q "$OURS_URL" $UW/_ours; git -C $UW/_ours checkout -q $OURS_COMMIT
  (cd $UW && python3 _ours/scripts/inject.py windows . "")
  done_ uw; fi
if step prune; then python3 $U/utils/prune_binaries.py $S $U/pruning.list; done_ prune; fi
if step tlb; then
  # midl.py wants Google's prebuilt .tlb files, which pruning.list deletes: put them back from the tarball
  grep 'win_build_output.*\.tlb' $U/pruning.list > $W/st/tlb.list
  T=chromium-$V; sed "s#^#$T/#" $W/st/tlb.list > $W/st/tlb.members
  rm -rf $W/st/tlbx && mkdir -p $W/st/tlbx && tar -xJf $W/chromium-$V-lite.tar.xz -C $W/st/tlbx -T $W/st/tlb.members
  (cd $W/st/tlbx/$T && find . -name '*.tlb' -exec cp --parents {} $S/ \;)
  n=0; while read -r t; do [ -f "$S/$t" ] && n=$((n+1)); done < $W/st/tlb.list; want=$(wc -l < $W/st/tlb.list); echo "tlb restored: $n of $want"
  [ "$want" -gt 0 ] && [ "$n" = "$want" ] || { echo "tlb: $n of $want restored" >&2; exit 2; }
  done_ tlb; fi
if step windeps; then
  python3 - "$UW/downloads.ini" "$W/win-src.ini" <<'PY'
import configparser, sys
c = configparser.RawConfigParser(); c.read(sys.argv[1])
o = configparser.RawConfigParser()
for s in ('directx-headers', 'webauthn', 'multimedia-redirection'):
    o.add_section(s); [o.set(s, k, v) for k, v in c.items(s)]
o.write(open(sys.argv[2], 'w'))
PY
  rm -rf $S/third_party/microsoft_dxheaders/src && mkdir -p $S/third_party/microsoft_dxheaders/src
  python3 $U/utils/downloads.py retrieve -i $W/win-src.ini -c $W/dl
  python3 $U/utils/downloads.py unpack -i $W/win-src.ini -c $W/dl $S
  done_ windeps; fi
if step patches; then
  python3 $U/utils/patches.py apply $S $U/patches
  # the Windows series without the two that assume a Windows host: lib-dom goes on after the Linux TypeScript (hosttools),
  # disable-rcpy is left out (the Linux rc runs)
  sed 's/[[:space:]]*#.*//' $UW/patches/series | grep -v '^\s*$' | grep -v -e windows-fix-typescript-lib-dom.patch -e windows-disable-rcpy.patch > $W/st/win-series.txt
  while read -r p; do patch -p1 -d $S --ignore-whitespace --no-backup-if-mismatch -s -i $UW/patches/$p; done < $W/st/win-series.txt
  done_ patches; fi
if step toolchains; then
  printf "solutions = []\ntarget_os = ['win']\n" > $W/.gclient
  python3 $S/tools/clang/scripts/update.py
  python3 $S/tools/rust/update_rust.py          # Google's Rust (with cc_bindings_from_rs); rustup's stable fails bytemuck
  python3 $S/build/linux/sysroot_scripts/install-sysroot.py --arch=amd64
  R=$S/build/toolchain/win/rc/linux64; curl -fsSLo $R/rc https://storage.googleapis.com/chromium-browser-clang/rc/"$(cat $R/rc.sha1)"
  echo "$(cat $R/rc.sha1)  $R/rc" | sha1sum -c
  chmod +x $R/rc
  done_ toolchains; fi
if step domsub; then python3 $U/utils/domain_substitution.py apply -r $U/domain_regex.list -f $U/domain_substitution.list $S; done_ domsub; fi
CB=$S/third_party/llvm-build/Release+Asserts/bin; export CC=$CB/clang CXX=$CB/clang++ AR=$CB/llvm-ar NM=$CB/llvm-nm LLVM_BIN=$CB
if step hosttools; then
  mkdir -p $W/dl/h && cd $W/dl/h
  curl -fsSLO https://nodejs.org/dist/v$NODE/node-v$NODE-linux-x64.tar.xz
  echo "$NODE_SHA256  node-v$NODE-linux-x64.tar.xz" | sha256sum -c
  T=$S/third_party/node/linux/node-linux-x64; rm -rf $T && mkdir -p $T && tar -C $T --strip-components=1 -xJf node-v$NODE-linux-x64.tar.xz
  curl -fsSLo ts.tgz https://github.com/microsoft/TypeScript/releases/download/v$TS/typescript-linux-x64.tgz
  echo "$TS_SHA256  ts.tgz" | sha256sum -c
  T=$S/third_party/typescript/linux-amd64/src; rm -rf $T && mkdir -p $T && tar -C $T --strip-components=1 -xzf ts.tgz
  sed "s#typescript/windows-amd64#typescript/linux-amd64#g" $UW/patches/ungoogled-chromium/windows/windows-fix-typescript-lib-dom.patch > $W/st/lib-dom.patch
  grep -q typescript/linux-amd64 $W/st/lib-dom.patch || { echo "lib-dom: the patch no longer names typescript/windows-amd64" >&2; exit 2; }
  # a rerun of the step finds it applied: skip it then, never apply it twice
  if patch -p1 -d $S -R --dry-run -f -s < $W/st/lib-dom.patch >/dev/null 2>&1; then echo "lib-dom: already applied"
  else patch -p1 -d $S --no-backup-if-mismatch -s < $W/st/lib-dom.patch; fi
  curl -fsSLo esb.tgz https://registry.npmjs.org/@esbuild/linux-x64/-/linux-x64-$ESBUILD.tgz
  echo "$ESBUILD_SHA256  esb.tgz" | sha256sum -c
  T=$S/third_party/devtools-frontend/src/third_party/esbuild; mkdir -p $T && tar -C $T --strip-components=1 -xzf esb.tgz && cp $T/bin/esbuild $T/esbuild
  # devtools' node_modules/esbuild is the pinned JS package with the pinned binary beside it - never npm's registry at
  # build time and never its install script (which would fetch a binary of its own)
  curl -fsSLo esbjs.tgz https://registry.npmjs.org/esbuild/-/esbuild-$ESBUILD.tgz
  echo "$ESBUILD_JS_SHA256  esbjs.tgz" | sha256sum -c
  M=$S/third_party/devtools-frontend/src/node_modules; rm -rf $M/esbuild $M/@esbuild/linux-x64
  mkdir -p $M/esbuild $M/@esbuild/linux-x64 && tar -C $M/esbuild --strip-components=1 -xzf esbjs.tgz && tar -C $M/@esbuild/linux-x64 --strip-components=1 -xzf esb.tgz
  mkdir -p $S/third_party/gperf/cipd/bin && ln -sf "$(command -v gperf)" $S/third_party/gperf/cipd/bin/gperf
  mkdir -p $S/third_party/dawn/tools/golang/linux-amd64/bin && ln -sf "$(command -v go)" $S/third_party/dawn/tools/golang/linux-amd64/bin/go
  mkdir -p $S/buildtools/linux64-format && ln -sf "$(command -v clang-format)" $S/buildtools/linux64-format/clang-format
  grep -q "'gn.exe'" $S/tools/gn/bootstrap/bootstrap.py || { echo "bootstrap.py no longer names 'gn.exe'" >&2; exit 2; }
  sed -i "s/'gn.exe'/'gn'/g" $S/tools/gn/bootstrap/bootstrap.py
  done_ hosttools; fi
if step vsfiles; then
  mountpoint -q $W/vs || { [ -f $W/vs.img ] || { truncate -s 16G $W/vs.img; mkfs.ext4 -q -O casefold -E encoding=utf8 $W/vs.img; }; mkdir -p $W/vs; mount -o loop $W/vs.img $W/vs; }
  # emptied first, never rsync --delete: the SDK has two folders that differ in case only (References/.../Isolated[Ww]indows...), one
  # here, and --delete takes the files of the one away for the other (2026-12-23)
  rm -rf -- "$W/vs/vs_files"; mkdir -p $W/vs/vs_files && chattr +F $W/vs/vs_files && rsync -a $W/msvc/ $W/vs/vs_files/
  # the tarball holds one MSVC version and the SDK 10.0.28000.0; anything else is a different tarball than the pin
  V2=$W/vs/vs_files; K=10.0.28000.0; mapfile -t MS < <(ls $V2/VC/Tools/MSVC)
  [ "${#MS[@]}" = 1 ] && [ -d "$V2/Windows Kits/10/Include/$K" ] || { echo "vsfiles: ${#MS[@]} MSVC versions or no SDK $K" >&2; exit 2; }
  M=${MS[0]}
  for d in sys64 sys32 sysarm64; do mkdir -p $V2/$d; done
  cp $V2/VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT/*.dll $V2/sys64/ 2>/dev/null || true
  cp "$V2/Windows Kits/10/Redist/$K/ucrt/DLLs/x64/"*.dll $V2/sys64/ 2>/dev/null || cp "$V2/Windows Kits/10/Redist/ucrt/DLLs/x64/"*.dll $V2/sys64/ 2>/dev/null || true
  python3 - "$V2" "$M" "$K" "$S/build/win_toolchain.json" <<'PY'
import json, sys
v, m, k, out = sys.argv[1:]
vc = ['VC', 'Tools', 'MSVC', m]; wk = ['Windows Kits', '10']
for cpu, host in (('x64', 'x64'), ('x86', 'x86'), ('arm64', 'arm64')):
    env = {
      'VSINSTALLDIR': [['.']], 'VCINSTALLDIR': [['VC']], 'VCToolsInstallDir': [vc],
      'INCLUDE': [vc + ['include'], vc + ['atlmfc', 'include']] + [wk + ['Include', k, d] for d in ('ucrt', 'um', 'shared', 'winrt', 'cppwinrt')],
      'LIB': [vc + ['lib', cpu], vc + ['atlmfc', 'lib', cpu]] + [wk + ['Lib', k, d, cpu] for d in ('ucrt', 'um')],
      'LIBPATH': [vc + ['lib', cpu], vc + ['atlmfc', 'lib', cpu]],
      'PATH': [vc + ['bin', 'Hostx64', host], wk + ['bin', k, 'x64']],
    }
    json.dump({'env': env}, open(v + '/Windows Kits/10/bin/SetEnv.%s.json' % cpu, 'w'), indent=1)
json.dump({'path': v, 'version': '2026', 'win_sdk': v + '/Windows Kits/10', 'wdk': v + '/wdk',
           'runtime_dirs': [v + '/sys64', v + '/sys32', v + '/sysarm64']}, open(out, 'w'), indent=1)
PY
  # dbghelp/dbgcore are not in the VS manifest: NuGet's DbgEng package, pinned
  mkdir -p $W/dl/dbg && cd $W/dl/dbg && curl -fsSLo dbgeng.nupkg https://api.nuget.org/v3-flatcontainer/microsoft.debugging.platform.dbgeng/$DBGENG/microsoft.debugging.platform.dbgeng.$DBGENG.nupkg
  echo "$DBGENG_SHA256  dbgeng.nupkg" | sha256sum -c
  rm -rf x && unzip -qo dbgeng.nupkg -d x
  K2="$V2/Windows Kits/10/Debuggers"; for a in x64:amd64 x86:x86 arm64:arm64; do mkdir -p "$K2/${a%%:*}"; cp x/content/${a##*:}/dbg*.dll "$K2/${a%%:*}/"; done
  done_ vsfiles; fi
mountpoint -q $W/vs || mount -o loop $W/vs.img $W/vs
if step pgo; then
  f=$(cat $S/chrome/build/win64.pgo.txt); [ "$f" = "$PGO_FILE" ] || { echo "the source names PGO profile $f, the pin is $PGO_FILE" >&2; exit 2; }
  mkdir -p $S/chrome/build/pgo_profiles && cp "$IN/$f" $S/chrome/build/pgo_profiles/
  echo "$PGO_SHA256  $S/chrome/build/pgo_profiles/$f" | sha256sum -c
  done_ pgo; fi
if step sccache; then
  if [ -f /dev/shm/sccache.env ]; then
    cd $W/dl && curl -fsSLO https://github.com/mozilla/sccache/releases/download/v$SCCACHE/sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz
    echo "$SCCACHE_SHA256  sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz" | sha256sum -c
    tar -xzf sccache-v$SCCACHE-x86_64-unknown-linux-musl.tar.gz && install -m755 sccache-v$SCCACHE-x86_64-unknown-linux-musl/sccache /usr/local/bin/sccache
  fi
  done_ sccache; fi
WRAP=""
if [ -f /dev/shm/sccache.env ] && [ ! -f $W/st/sccache-off ]; then
  # the trace off while the credentials are read: set -x would print every SCCACHE_WEBDAV_* assignment into the log
  # (secret-read: begin/end mark the only place a secret is read; test-secret-trace.sh runs it with a seeded value)
  # secret-read: begin
  # the file is parsed, never sourced (nothing in it runs, no error echoes a line); only the SCCACHE_WEBDAV_* names are
  # taken, and they reach the sccache server alone: exported only inside the subshell that execs it, so ninja and the
  # compilers never see them
  { set +x; } 2>/dev/null
  # a CRLF line end and an 'export ' prefix are taken; ENDPOINT, USERNAME and PASSWORD must all be there (a missing
  # one is named, never a value), else the build goes on without sccache. The values reach sccache through the
  # environment of a subshell that execs it - never a command line (/proc/<pid>/cmdline is readable by every user)
  ccenv=(); have=" "
  while IFS= read -r l || [ -n "$l" ]; do
    l=${l%$'\r'}; l=${l#export }
    [[ $l =~ ^(SCCACHE_WEBDAV_(ENDPOINT|USERNAME|PASSWORD|KEY_PREFIX))=(.*)$ ]] || continue
    n=${BASH_REMATCH[1]}; k=${BASH_REMATCH[2]}; v=${BASH_REMATCH[3]}
    if [[ $v =~ ^\"(.*)\"$ || $v =~ ^\'(.*)\'$ ]]; then v=${BASH_REMATCH[1]}; fi
    ccenv+=("$n=$v"); have+="$k "
  done < /dev/shm/sccache.env 2>/dev/null
  missing=""; for k in ENDPOINT USERNAME PASSWORD; do [[ $have == *" $k "* ]] || missing+=" SCCACHE_WEBDAV_$k"; done
  if [ -z "$missing" ]; then
    ( export SCCACHE_IDLE_TIMEOUT=0 SCCACHE_DIRECT=false "${ccenv[@]}"; exec sccache --start-server ) >/dev/null 2>&1 || true
  fi
  [ -z "$missing" ] || echo "sccache.env lacks$missing - the build goes on without sccache"
  # BASH_REMATCH would keep the last value matched: match a name over it
  [[ ${k:-none} =~ ^[A-Z_a-z]+$ ]] || true; ccenv=(); unset l n k v; set -x
  # secret-read: end
  if [ -z "$missing" ]; then export SCCACHE_IDLE_TIMEOUT=0 SCCACHE_DIRECT=false; WRAP=sccache; fi
fi
# args.gn is written every run (SYMBOLS and sccache may differ between runs on one /w)
if true; then
  mkdir -p $S/out/Default
  { cat $U/flags.gn; echo; grep -vE '^(clang_version|rust_crubit_root|symbol_level|use_sysroot)=' $UW/flags.windows.gn; echo
    echo 'target_os="win"'; echo 'v8_use_metagen=false'; echo 'rust_sysroot_absolute=""'; echo 'use_sysroot=true'
    echo "symbol_level=$SYMBOLS"
    # sccache cannot cache a Clang-modules compile (-fmodules, -fmodules-cache-path: 2,064 of 2,217 calls in the first try)
    [ -n "$WRAP" ] && echo 'use_clang_modules=false'; } > $S/out/Default/args.gn
fi
cd $S
sed -i '/^cc_wrapper=/d' out/Default/args.gn; [ -n "$WRAP" ] && echo 'cc_wrapper="sccache"' >> out/Default/args.gn
if step gn; then ./tools/gn/bootstrap/bootstrap.py -o out/Default/gn --skip-generate-buildfiles; done_ gn; fi
./out/Default/gn gen out/Default --fail-on-unused-args
if [ -n "$WRAP" ] && step smoke; then
  # base (~2,900 steps) must reach the WebDAV cache without errors, else the build goes on without it
  # the stats must name the WebDAV cache: a server that came up without it caches on the local disk
  if timeout 900 ninja -C out/Default base && sccache --show-stats > $W/st/smoke.stats 2>&1 && smoke_ok $W/st/smoke.stats; then echo SCCACHE-OK
  else echo SCCACHE-DROPPED; cat $W/st/smoke.stats || true; touch $W/st/sccache-off; WRAP=""; sed -i -e '/^cc_wrapper=/d' -e '/^use_clang_modules=/d' out/Default/args.gn; ./out/Default/gn gen out/Default; fi
  done_ smoke; fi
# snapshot_blob.bin: a cross build cannot run the target v8_context_snapshot_generator, so V8 uses its plain startup
# snapshot, which chrome needs beside chrome.exe; build it by name (the 2026-12-17 crash: 'Error loading V8 startup snapshot file')
# the final args.gn (SYMBOLS, sccache on or off) differs from the one ninja built with: build and package again
a=$(sha256sum < out/Default/args.gn); if [ "$(cat $W/st/args.sha 2>/dev/null || true)" != "$a" ]; then rm -f $W/st/ninja.done $W/st/package.done; echo "$a" > $W/st/args.sha; fi
if step ninja; then time ninja -C out/Default chrome snapshot_blob.bin; done_ ninja; fi
# d3dcompiler_47.dll: Chromium's copy step takes it from the SDK's Redist/D3D (in the toolchain tarball); target chrome
# alone does not run it, so build it by name; the pinned stock copy is the fallback only
if [ ! -f out/Default/d3dcompiler_47.dll ]; then ninja -C out/Default d3dcompiler_47.dll || echo "d3dcompiler_47.dll: no build target - the SDK's or the pinned copy next"; fi
if [ ! -f out/Default/d3dcompiler_47.dll ] && [ -f "$W/vs/vs_files/Windows Kits/10/Redist/D3D/x64/d3dcompiler_47.dll" ]; then
  cp "$W/vs/vs_files/Windows Kits/10/Redist/D3D/x64/d3dcompiler_47.dll" out/Default/; fi
if [ ! -f out/Default/d3dcompiler_47.dll ]; then
  echo "$D3DC_SHA256  $IN/d3dcompiler_47.dll" | sha256sum -c
  cp $IN/d3dcompiler_47.dll out/Default/; fi
if step package; then
  [ -n "$WRAP" ] && sccache --show-stats > $OUT/sccache.stats 2>&1 || true
  echo "$STOCK_FILES_SHA256  $IN/stock-files.txt" | sha256sum -c
  python3 -I - <<PY
import sys; from pathlib import Path
sys.path.insert(0, "$U/utils")
import filescfg
out = Path("$S/out/Default"); dst = Path("$OUT/ungoogled-chromium_$V-$(cat $U/revision.txt).$(cat $UW/revision.txt)_windows_x64.zip")
ex = {Path(p) for p in ("mini_installer.exe", "mini_installer_exe_version.rc", "setup.exe", "chrome.packed.7z")}
filescfg.create_archive(filescfg.filescfg_generator(Path("$S/chrome/tools/build/win/FILES.cfg"), out, "x64", ex), tuple(), out, dst, None)
import zipfile
top = dst.name[:-len(".zip")]
with zipfile.ZipFile(dst, "a", zipfile.ZIP_DEFLATED) as z:
    names = {n.rsplit("/", 1)[-1] for n in z.namelist()}
    for f in ("snapshot_blob.bin", "v8_context_snapshot.bin", "d3dcompiler_47.dll"):
        if f not in names and (out / f).is_file():
            z.write(out / f, top + "/" + f); names.add(f); print("added", f, "(FILES.cfg left it out)")
    if not names & {"snapshot_blob.bin", "v8_context_snapshot.bin"}: sys.exit("REFUSED: the zip has no V8 snapshot file")
    ours = {i.filename.split("/", 1)[1]: i.file_size for i in z.infolist() if "/" in i.filename and not i.is_dir()}
stock = dict(l.rstrip("\n").split("\t") for l in open("$IN/stock-files.txt") if l.strip())
# stock ships v8_context_snapshot.bin, which a cross build cannot generate; snapshot_blob.bin stands in for it
missing = sorted(f for f in stock if f not in ours and not (f == "v8_context_snapshot.bin" and "snapshot_blob.bin" in ours))
for f in sorted(set(stock) & set(ours)):
    a, b = int(stock[f]), ours[f]
    if not f.startswith("locales/") and abs(a - b) > 0.1 * max(a, 1): print("SIZE  %s stock %d ours %d" % (f, a, b))
print("only ours:", sorted(set(ours) - set(stock)))
if missing: sys.exit("REFUSED: stock ships what ours lacks: " + ", ".join(missing))
print(dst, dst.stat().st_size)
PY
  grep -n -B2 -A6 "snapshot_blob\|v8_context_snapshot" chrome/tools/build/win/FILES.cfg > $OUT/filescfg-snapshot.txt || true
  cp out/Default/args.gn $OUT/args.gn
  { echo "chromium $V"; echo "packaging $UW_COMMIT"; echo "ungoogled-chromium $U_COMMIT"; echo "patches $OURS_COMMIT"; echo "symbols $SYMBOLS"
    third_party/llvm-build/Release+Asserts/bin/clang --version | head -n 1; third_party/rust-toolchain/bin/rustc --version || true; } > $OUT/versions.txt
  for p in chrome.dll.pdb chrome.exe.pdb chrome_elf.dll.pdb; do if [ -f out/Default/$p ]; then zstd -q -T0 -10 -f out/Default/$p -o $OUT/$p.zst; fi; done
  # SYMBOLS=0 makes no PDBs: list what is there, never a literal *.zst
  cd $OUT
  shopt -s nullglob
  sha256sum -- *.zip *.zst args.gn versions.txt > SHA256SUMS
  shopt -u nullglob
  done_ package; fi
echo WINCROSS-DONE
